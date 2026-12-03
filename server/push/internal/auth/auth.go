// Package auth verifies the signature an ANet agent puts on a request to anet-push.
//
// The scheme mirrors relayauth v2 (ANetCore/relayauth): four headers X-ANet-AID, X-ANet-TS,
// X-ANet-Seq, X-ANet-Sig, an Ed25519 signature by the key of the AID's KEL at key_state_seq over
// a preimage that binds the action, the signer, the audience, the time and a hash of the method,
// request target and body. Differences, all deliberate:
//
//   - the preimage prefix is "anet-push/v1/", not "anet-relay/v2/", so a signature made for the
//     push relay can never be presented to a hub, nor the other way round;
//   - the audience is this relay's service id (Config.Service), not a hub AID;
//   - only the CURRENT key state is accepted (no rotation grace): a push registration is cheap to
//     redo, and a retired key must not be able to re-point pushes.
//
// The replay rule is the hub's RC1, reduced: a signed time is accepted once, within MaxSkew of
// the relay's clock, above a per-signer floor that trails the largest accepted time by 30 s, and
// above the relay's start time. State is in memory only.
package auth

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/relayauth"
)

// Prefix opens every preimage this package builds.
const Prefix = "anet-push/v1/"

// Actions. Lowercase words with "-" and no "/", which separates the preimage fields.
const (
	ActionRegister     = "push-register"
	ActionUnregister   = "push-unregister"
	ActionLiveActivity = "push-live-activity"
)

// Preimage is the exact bytes a client signs:
//
//	"anet-push/v1/" + action + "/" + aid + "/" + service + "/" + decimal(ts) + "/" +
//	base64url(SHA-256(method 0x00 target 0x00 body))
//
// target is the origin-form request target as sent, the escaped path plus "?query" if any, so a
// proxy in front of the relay must not rewrite it. "/" and "%" in the three text fields are
// percent-escaped, as relayauth.PreimageV2 does.
func Preimage(action, aid, service string, ts uint64, method, target string, body []byte) []byte {
	h := sha256.New()
	h.Write([]byte(method))
	h.Write([]byte{0})
	h.Write([]byte(target))
	h.Write([]byte{0})
	h.Write(body)
	digest := base64.RawURLEncoding.EncodeToString(h.Sum(nil))
	return []byte(Prefix + esc(action) + "/" + esc(aid) + "/" + esc(service) + "/" +
		strconv.FormatUint(ts, 10) + "/" + digest)
}

func esc(s string) string {
	if !strings.ContainsAny(s, "/%") {
		return s
	}
	return strings.NewReplacer("%", "%25", "/", "%2F").Replace(s)
}

// Signer is what a client needs to sign: *identity.Controller satisfies it.
type Signer interface {
	AID() string
	Sign(objPreimage []byte) (sig []byte, keyStateSeq uint64)
}

// SignRequest sets the four headers on r for body, signed by s at time ts (unix ms).
func SignRequest(r *http.Request, s Signer, action, service string, ts uint64, body []byte) {
	target := r.URL.EscapedPath()
	if r.URL.RawQuery != "" {
		target += "?" + r.URL.RawQuery
	}
	sig, seq := s.Sign(Preimage(action, s.AID(), service, ts, r.Method, target, body))
	r.Header.Set(relayauth.HeaderAID, s.AID())
	r.Header.Set(relayauth.HeaderTS, strconv.FormatUint(ts, 10))
	r.Header.Set(relayauth.HeaderSeq, strconv.FormatUint(seq, 10))
	r.Header.Set(relayauth.HeaderSig, relayauth.EncodeSig(sig))
}

// Error is a refusal with an HTTP status and a stable reason code.
type Error struct {
	Status int
	Reason string
	Detail string
}

func (e *Error) Error() string { return e.Reason + ": " + e.Detail }

func fail(status int, reason, detail string) *Error { return &Error{status, reason, detail} }

// KELSource returns the key event log of an AID as the hub serves it.
type KELSource interface {
	// KEL returns the KEL bytes and whether the AID is registered (not merely remembered) at the
	// hub. A nil KEL with a nil error means the hub does not know the AID.
	KEL(ctx context.Context, aid string) (kel []byte, registered bool, err error)
}

// HubKELs fetches KELs from a hub's GET /agents/{aid}/kel.
type HubKELs struct {
	BaseURL string // e.g. http://127.0.0.1:8088
	Client  *http.Client
}

type kelView struct {
	AID        string `json:"aid"`
	KEL        string `json:"kel"`
	Registered bool   `json:"registered"`
}

// KEL implements KELSource.
func (h *HubKELs) KEL(ctx context.Context, aid string) ([]byte, bool, error) {
	cl := h.Client
	if cl == nil {
		cl = &http.Client{Timeout: 5 * time.Second}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(h.BaseURL, "/")+"/agents/"+aid+"/kel", nil)
	if err != nil {
		return nil, false, err
	}
	resp, err := cl.Do(req)
	if err != nil {
		return nil, false, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return nil, false, err
	}
	switch {
	case resp.StatusCode == http.StatusNotFound:
		return nil, false, nil
	case resp.StatusCode != http.StatusOK:
		return nil, false, fmt.Errorf("hub answered %d", resp.StatusCode)
	}
	var v kelView
	if err := json.Unmarshal(body, &v); err != nil {
		return nil, false, err
	}
	if v.AID != aid {
		return nil, false, errors.New("hub answered for another AID")
	}
	kel, err := base64.RawURLEncoding.DecodeString(v.KEL)
	if err != nil {
		return nil, false, err
	}
	return kel, v.Registered, nil
}

// Limits.
const (
	// KELTTL is how long a fetched KEL is trusted before the next request refetches it.
	KELTTL = 5 * time.Minute
	// UnknownTTL is how long "the hub does not know this AID" is remembered.
	UnknownTTL = 20 * time.Second
	// RefreshAfter is the age a cached KEL must have before a failed verification refetches it:
	// a key rotated at the hub is picked up at once, a flood of bad signatures cannot hammer it.
	RefreshAfter = 2 * time.Second

	maxKELCache  = 20000
	maxSigners   = 200000
	replayK      = 64
	replayWindow = 30_000 // ms; the floor trails the largest accepted time by this much
)

type kelEntry struct {
	kel     []identity.SignedEvent
	states  []identity.KeyState
	unknown bool // the hub does not know the AID
	notReg  bool // the hub holds only a tombstone
	fetched time.Time
}

// Verifier checks signed requests.
type Verifier struct {
	// Service is the audience bound into every preimage.
	Service string
	KELs    KELSource
	Now     func() time.Time
	// MaxBody caps the body read for hashing. 8 KiB when zero.
	MaxBody int64

	mu      sync.Mutex
	cache   map[string]*kelEntry
	signers map[string]*signer
	gone    uint64 // floor of a signer without state: the relay's start
	started bool
}

type signer struct {
	floor, maxSeen uint64
	recent         []uint64
	last           time.Time
}

func (v *Verifier) now() time.Time {
	if v.Now != nil {
		return v.Now()
	}
	return time.Now()
}

// Start fixes the relay's start time: nothing signed before it is accepted, whether or not the
// relay was up when it was signed. Call it when the server starts; Verify calls it if nobody did.
func (v *Verifier) Start() {
	v.mu.Lock()
	defer v.mu.Unlock()
	v.init()
}

// init requires v.mu.
func (v *Verifier) init() {
	if v.started {
		return
	}
	v.started = true
	v.cache = map[string]*kelEntry{}
	v.signers = map[string]*signer{}
	v.gone = uint64(max(v.now().UnixMilli()-1, 0))
}

// Verify authenticates r for action and returns the signer's AID and the body it read.
// The body is read here, because the signature covers its bytes.
func (v *Verifier) Verify(ctx context.Context, r *http.Request, action string) (string, []byte, *Error) {
	v.Start()
	aid, ts, seq, sig, e := parseHeaders(r)
	if e != nil {
		return "", nil, e
	}
	nowMS := v.now().UnixMilli()
	if !inWindow(ts, nowMS) {
		return "", nil, fail(http.StatusUnauthorized, "ts_outside_window",
			"X-ANet-TS is more than 5 minutes from this relay's clock")
	}
	lim := v.MaxBody
	if lim <= 0 {
		lim = 8 << 10
	}
	body, err := io.ReadAll(http.MaxBytesReader(nil, r.Body, lim))
	if err != nil {
		return "", nil, fail(http.StatusRequestEntityTooLarge, "body_too_large", "request body over the limit")
	}
	target := r.URL.EscapedPath()
	if r.URL.RawQuery != "" {
		target += "?" + r.URL.RawQuery
	}
	pre := Preimage(action, aid, v.Service, ts, r.Method, target, body)
	if e := v.checkSig(ctx, aid, seq, ts, pre, sig); e != nil {
		return "", nil, e
	}
	// Replay is judged only for a request whose signature is good, so that a stranger cannot
	// burn an AID's times with forged requests.
	if e := v.acceptTime(aid, ts, nowMS); e != nil {
		return "", nil, e
	}
	return aid, body, nil
}

func parseHeaders(r *http.Request) (aid string, ts, seq uint64, sig []byte, e *Error) {
	one := func(name string) (string, bool) {
		vs := r.Header.Values(name)
		if len(vs) != 1 || vs[0] == "" {
			return "", false
		}
		return vs[0], true
	}
	a, ok1 := one(relayauth.HeaderAID)
	t, ok2 := one(relayauth.HeaderTS)
	s, ok3 := one(relayauth.HeaderSeq)
	g, ok4 := one(relayauth.HeaderSig)
	if !ok1 || !ok2 || !ok3 || !ok4 {
		return "", 0, 0, nil, fail(http.StatusUnauthorized, "auth_headers",
			"X-ANet-AID, X-ANet-TS, X-ANet-Seq and X-ANet-Sig are required, once each")
	}
	if !identity.ValidAID(a) {
		return "", 0, 0, nil, fail(http.StatusUnauthorized, "bad_aid", "X-ANet-AID is not an AID")
	}
	var err error
	if ts, err = strconv.ParseUint(t, 10, 64); err != nil || strconv.FormatUint(ts, 10) != t {
		return "", 0, 0, nil, fail(http.StatusUnauthorized, "bad_ts", "X-ANet-TS is not canonical decimal")
	}
	if seq, err = strconv.ParseUint(s, 10, 64); err != nil || strconv.FormatUint(seq, 10) != s {
		return "", 0, 0, nil, fail(http.StatusUnauthorized, "bad_seq", "X-ANet-Seq is not canonical decimal")
	}
	if sig, err = relayauth.DecodeSig(g); err != nil {
		return "", 0, 0, nil, fail(http.StatusUnauthorized, "bad_sig", err.Error())
	}
	return a, ts, seq, sig, nil
}

func inWindow(ts uint64, now int64) bool {
	if ts > 1<<62 {
		return false
	}
	d := now - int64(ts)
	if d < 0 {
		d = -d
	}
	return d <= relayauth.MaxSkewMillis
}

// checkSig verifies sig under the current key of aid's KEL, refetching the KEL once when the
// cached copy was old enough to be out of date.
func (v *Verifier) checkSig(ctx context.Context, aid string, seq, ts uint64, pre, sig []byte) *Error {
	for attempt := 0; ; attempt++ {
		ent, fresh, err := v.entry(ctx, aid, attempt > 0)
		if err != nil {
			return fail(http.StatusServiceUnavailable, "hub_unavailable", "the hub could not be asked for this AID's keys")
		}
		if ent.unknown {
			return fail(http.StatusUnauthorized, "unknown_aid", "the hub this relay serves does not know this AID")
		}
		if ent.notReg {
			return fail(http.StatusUnauthorized, "not_registered", "this AID is not registered at the hub any more")
		}
		last := uint64(len(ent.states) - 1)
		var verr error
		switch {
		case seq != last:
			verr = errors.New("X-ANet-Seq is not the AID's current key state")
		default:
			verr = identity.VerifyObject(ent.kel, aid, seq, ts, pre, sig)
		}
		if verr == nil {
			return nil
		}
		if fresh || attempt > 0 || v.now().Sub(ent.fetched) < RefreshAfter {
			return fail(http.StatusUnauthorized, "bad_signature", verr.Error())
		}
	}
}

// entry returns aid's parsed KEL, from the cache or the hub. fresh reports it was just fetched.
func (v *Verifier) entry(ctx context.Context, aid string, force bool) (*kelEntry, bool, error) {
	now := v.now()
	v.mu.Lock()
	if e := v.cache[aid]; e != nil && !force {
		ttl := KELTTL
		if e.unknown {
			ttl = UnknownTTL
		}
		if now.Sub(e.fetched) < ttl {
			v.mu.Unlock()
			return e, false, nil
		}
	}
	v.mu.Unlock()
	raw, registered, err := v.KELs.KEL(ctx, aid)
	if err != nil {
		return nil, false, err
	}
	e := &kelEntry{fetched: now}
	if raw == nil {
		e.unknown = true
	} else {
		kel, err := identity.UnmarshalKEL(raw)
		var states []identity.KeyState
		if err == nil {
			states, err = identity.Replay(kel)
		}
		if err != nil || len(states) == 0 || states[len(states)-1].AID != aid {
			e.unknown = true // a KEL that does not replay to this AID names nobody
		} else {
			e.kel, e.states, e.notReg = kel, states, !registered
		}
	}
	v.mu.Lock()
	if len(v.cache) >= maxKELCache {
		clear(v.cache)
	}
	v.cache[aid] = e
	v.mu.Unlock()
	return e, true, nil
}

// acceptTime is the reduced RC1 for a verified signature.
func (v *Verifier) acceptTime(aid string, ts uint64, nowMS int64) *Error {
	v.mu.Lock()
	defer v.mu.Unlock()
	s := v.signers[aid]
	if s == nil {
		if len(v.signers) >= maxSigners {
			v.sweepLocked(nowMS)
			if len(v.signers) >= maxSigners {
				return fail(http.StatusServiceUnavailable, "busy", "too many signers; try again later")
			}
		}
		if ts <= v.gone {
			return fail(http.StatusUnauthorized, "ts_stale", "signed before this relay started")
		}
		s = &signer{floor: v.gone}
		v.signers[aid] = s
	}
	if ts <= s.floor {
		return fail(http.StatusUnauthorized, "ts_stale", "X-ANet-TS is at or below the floor of this signer")
	}
	i, seen := slices.BinarySearch(s.recent, ts)
	if seen {
		return fail(http.StatusUnauthorized, "replayed", "this request was accepted before")
	}
	s.recent = slices.Insert(s.recent, i, ts)
	s.maxSeen = max(s.maxSeen, ts)
	if s.maxSeen > replayWindow && s.maxSeen-replayWindow > s.floor {
		s.raise(s.maxSeen - replayWindow)
	}
	for len(s.recent) > replayK {
		s.raise(s.recent[0])
	}
	s.last = v.now()
	return nil
}

func (s *signer) raise(f uint64) {
	s.floor = f
	j, _ := slices.BinarySearch(s.recent, f+1)
	n := copy(s.recent, s.recent[j:])
	s.recent = s.recent[:n]
}

// sweepLocked drops signers whose newest accepted time is older than the window: nothing they
// ever signed can be accepted again, and their floor is below gone's successor anyway.
func (v *Verifier) sweepLocked(nowMS int64) {
	limit := nowMS - relayauth.MaxSkewMillis
	for aid, s := range v.signers {
		if limit > 0 && max(s.floor, s.maxSeen) < uint64(limit) {
			delete(v.signers, aid)
			v.gone = max(v.gone, s.floor, s.maxSeen)
		}
	}
}

// Sweep drops stale replay state; the server calls it from a ticker.
func (v *Verifier) Sweep() {
	v.mu.Lock()
	defer v.mu.Unlock()
	v.init()
	v.sweepLocked(v.now().UnixMilli())
}
