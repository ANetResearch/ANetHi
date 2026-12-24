package server

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"io"
	"math"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/store"
)

// Ring calls (the feature ring of ANet Inbox 0.4.1). For an event the owner should hear while
// away from the computer, the Inbox seals a short ring body under a key that only the phone and
// the Inbox hold and posts it here, directly, with the phone's ring token T. The relay looks up
// hex(SHA-256(T)), which the phone registered, and sends the phone one alert push that carries
// the sealed body (apns.RingPayload). The call is not signed: the Inbox has no key of its own;
// the token, which only the phone and that Inbox can derive, is what admits the call. The relay
// sees the token while it handles a call and stores only its hash; it never sees the ring
// secret, the keys or anything the body says.

// Sizes of a ring call on the wire (base64url without padding), as the Inbox's contract fixes
// them.
const (
	MaxRingCallBytes = 4096 // the body of POST /push/v1/ring
	RingVersion      = 1
	ringTokenLen     = 43   // the ring token: 32 bytes
	ringTokenBytes   = 32   //
	ringSealedLen    = 2086 // the sealed ring body: nonce, 1536 bytes of padded body, tag
	ringSealedBytes  = 1564 //
	ringCollapseLen  = 22   // the collapse value: 16 bytes of an HMAC the relay cannot check
	ringCollapseRaw  = 16   //
)

// Reasons of a refused ring call.
const (
	ReasonBadBody     = "bad_body"
	ReasonBadToken    = "bad_token"
	ReasonBadRingBody = "bad_ring_body"
	ReasonBadCollapse = "bad_collapse"
	ReasonUnknownRing = "unknown_ring"
	ReasonRateLimited = "rate_limited"
	ReasonAPNs        = "apns_failed"  // 502: APNs could not be reached or failed for now; try again
	ReasonAPNsRefused = "apns_refused" // 400: APNs refused the push for good; trying again cannot help
)

// RingRequest is the body of POST /push/v1/ring.
type RingRequest struct {
	V        int    `json:"v"`
	Token    string `json:"token"`
	Body     string `json:"body"`
	Collapse string `json:"collapse"`
}

var ringB64 = base64.RawURLEncoding.Strict()

// ringField decodes s, which must be exactly chars characters of base64url without padding for
// exactly n bytes (canonical: unused bits zero).
func ringField(s string, chars, n int) ([]byte, bool) {
	if len(s) != chars {
		return nil, false
	}
	b, err := ringB64.DecodeString(s)
	if err != nil || len(b) != n {
		return nil, false
	}
	return b, true
}

// RingHash is the hash a phone registers for a ring token and the relay looks up:
// hex(SHA-256(T)) of the token's 32 bytes.
func RingHash(token []byte) string {
	h := sha256.Sum256(token)
	return hex.EncodeToString(h[:])
}

// hRing serves POST /push/v1/ring: its own limiter, the body (at most MaxRingCallBytes, strict
// JSON), the checks of the call, the lookup of the token's hash, the limits per ring token and
// per device, then the push. It answers 202 once APNs took the push.
func (s *Server) hRing(w http.ResponseWriter, r *http.Request) {
	h := &s.health
	now := s.Now()
	if !s.ringLimiter.allow(now) {
		h.ringsLimited.Add(1)
		w.Header().Set("Retry-After", "1")
		writeErr(w, http.StatusTooManyRequests, ReasonRateLimited, "too many ring calls")
		return
	}
	refuse := func(reason, detail string) {
		h.ringsRefused.Add(1)
		writeErr(w, http.StatusBadRequest, reason, detail)
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, MaxRingCallBytes))
	if err != nil {
		refuse(ReasonBadBody, "a ring call is at most 4096 bytes")
		return
	}
	var req RingRequest
	if err := decodeStrict(body, &req); err != nil {
		refuse(ReasonBadBody, "a ring call is {v, token, body, collapse}")
		return
	}
	if req.V != RingVersion {
		refuse(ReasonBadBody, "v is 1")
		return
	}
	token, ok := ringField(req.Token, ringTokenLen, ringTokenBytes)
	if !ok {
		refuse(ReasonBadToken, "token is 43 characters of base64url")
		return
	}
	if _, ok := ringField(req.Body, ringSealedLen, ringSealedBytes); !ok {
		refuse(ReasonBadRingBody, "body is 2086 characters of base64url")
		return
	}
	if _, ok := ringField(req.Collapse, ringCollapseLen, ringCollapseRaw); !ok {
		refuse(ReasonBadCollapse, "collapse is 22 characters of base64url")
		return
	}
	hash := RingHash(token)
	ctx := r.Context()
	unknown := func() {
		h.ringsUnknown.Add(1)
		writeErr(w, http.StatusNotFound, ReasonUnknownRing, "no device registered this ring")
	}
	aid, apnsToken, found, err := s.Rings.Lookup(ctx, hash)
	if err != nil {
		s.Log.Printf("ring %s: ring store: %v", Hash(hash), err)
		writeErr(w, http.StatusInternalServerError, "store", "could not read the rings")
		return
	}
	if !found {
		unknown()
		return
	}
	dev, found, err := s.Store.Device(ctx, aid, apnsToken)
	if err != nil {
		s.Log.Printf("ring %s: device store: %v", Hash(hash), err)
		writeErr(w, http.StatusInternalServerError, "store", "could not read the devices")
		return
	}
	if !found {
		// The device row went (dropped past the device limit, or a store restored apart).
		_ = s.Rings.DeleteHash(ctx, hash)
		s.Log.Printf("ring %s: no device for aid=%s token=%s; ring removed", Hash(hash), Hash(aid), Hash(apnsToken))
		unknown()
		return
	}
	if wait := s.ringLimits.take(hash, aid+"/"+apnsToken, now); wait > 0 {
		h.ringsLimited.Add(1)
		w.Header().Set("Retry-After", strconv.Itoa(int(math.Ceil(wait.Seconds()))))
		writeErr(w, http.StatusTooManyRequests, ReasonRateLimited, "too many rings for this device")
		return
	}
	res := s.disp.ring(dev, req.Body, req.Collapse)
	switch {
	case res.OK():
		h.ringsAccepted.Add(1)
		s.Log.Printf("ring %s: sent to aid=%s token=%s", Hash(hash), Hash(aid), Hash(apnsToken))
		writeJSON(w, http.StatusAccepted, map[string]any{"ok": true})
	case res.Dead():
		// deliver removed the token and its rings: the phone registers again and declares again
		unknown()
	case !res.Retryable():
		// A permanent refusal (a 4xx other than 429, such as PayloadTooLarge or BadCollapseId):
		// the same call can never succeed, so the Inbox drops it at once and sends its hub wake.
		h.ringsFailed.Add(1)
		s.Log.Printf("ring %s: APNs refused it (%d %s)", Hash(hash), res.Status, res.Reason)
		writeErr(w, http.StatusBadRequest, ReasonAPNsRefused, "APNs refused the push; trying again cannot help")
	default:
		// network failure, timeout, 429 or 5xx after deliver's retries
		h.ringsFailed.Add(1)
		writeErr(w, http.StatusBadGateway, ReasonAPNs, "APNs did not take the push; try again")
	}
}

// ring sends one ring push to dev and waits for APNs (with deliver's retries, at most
// Cfg.RingWait). Rings are not coalesced: each one is an event of its own. The ring's
// content-available does the work of a wake, so while the ring is on its way the device's
// pending trailing wake is stopped and the ring counts as its latest wake: no silent push can
// take the place of a ring that APNs stores for an offline phone (APNs keeps one per app) for
// at least the wake interval. That holds only for a ring APNs accepted: when it is not
// accepted, ringDone puts the device's wakes back as they were.
func (d *dispatcher) ring(dev store.Device, sealed, collapse string) apns.Result {
	key := dev.AID + "/" + dev.Token
	now := d.s.Now()
	d.mu.Lock()
	st := d.state[key]
	if st == nil {
		st = &devState{}
		d.state[key] = st
	}
	if st.rings == 0 {
		st.ringBefore, st.ringHeld, st.ringOK = st.last, false, false
	}
	st.rings++
	if st.timer != nil {
		st.timer.Stop()
		st.timer = nil
		st.ringHeld = true
	}
	st.last, st.lastByRing = now, true
	d.mu.Unlock()
	n := apns.Notification{Env: dev.Env, Token: dev.Token, Topic: d.s.Cfg.Topic, PushType: apns.TypeAlert, Priority: 10,
		CollapseID: collapse, Expiration: now.Add(d.s.Cfg.RingTTL), Payload: apns.RingPayload(sealed, collapse)}
	ctx, cancel := context.WithTimeout(d.ctx, d.s.Cfg.RingWait)
	defer cancel()
	res := d.s.deliver(ctx, dev.AID, n, nil)
	d.ringDone(key, st, dev, res)
	return res
}

// ringDone ends a ring of ring. When the last ring in flight for the device ends and none was
// accepted (and the token is not dead), the device's latest wake goes back to what it was
// before the rings, unless a silent push went out meanwhile, and a wake that was due or held
// back for the rings is sent: at once if the wake interval allows it, else at the interval's
// end.
func (d *dispatcher) ringDone(key string, st *devState, dev store.Device, res apns.Result) {
	d.mu.Lock()
	st.rings--
	if res.OK() {
		st.ringOK = true
	}
	if st.rings > 0 || st.ringOK || res.Dead() || !st.lastByRing || d.state[key] != st {
		// another ring is still on its way; a ring was accepted; the token is gone; a silent
		// push went out since (its own interval rules); or the AID unregistered
		d.mu.Unlock()
		return
	}
	st.last, st.lastByRing = st.ringBefore, false
	again := st.ringHeld || st.timer != nil
	st.ringHeld = false
	if st.timer != nil { // armed against the ring's time: arm it again against the restored one
		st.timer.Stop()
		st.timer = nil
	}
	d.mu.Unlock()
	if again && (dev.Alert || dev.Wake) {
		d.notify(dev)
	}
}

// ---- limits per ring token and per device ----

// ringLimits holds a token bucket per ring hash (a burst, then one per RingHashEvery) and per
// device (RingDeviceHour an hour). A call takes from both, or from neither.
type ringLimits struct {
	mu        sync.Mutex
	hash, dev bucketKind
	buckets   map[string]*bucket
	lastPrune time.Time
}

type bucketKind struct {
	rate  float64 // tokens per second
	burst float64
}

type bucket struct {
	tokens float64
	last   time.Time
}

func newRingLimits(cfg Config) *ringLimits {
	return &ringLimits{
		hash:    bucketKind{rate: 1 / cfg.RingHashEvery.Seconds(), burst: float64(cfg.RingHashBurst)},
		dev:     bucketKind{rate: float64(cfg.RingDeviceHour) / 3600, burst: float64(cfg.RingDeviceHour)},
		buckets: map[string]*bucket{},
	}
}

func (l *ringLimits) level(key string, k bucketKind, now time.Time) *bucket {
	b := l.buckets[key]
	if b == nil {
		b = &bucket{tokens: k.burst, last: now}
		l.buckets[key] = b
	}
	if now.After(b.last) {
		b.tokens = min(k.burst, b.tokens+now.Sub(b.last).Seconds()*k.rate)
		b.last = now
	}
	return b
}

// take returns 0 and takes a token from the hash's and the device's bucket, or returns how long
// to wait until both have one.
func (l *ringLimits) take(hash, device string, now time.Time) time.Duration {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.prune(now)
	hb := l.level("h/"+hash, l.hash, now)
	db := l.level("d/"+device, l.dev, now)
	var wait float64
	if hb.tokens < 1 {
		wait = max(wait, (1-hb.tokens)/l.hash.rate)
	}
	if db.tokens < 1 {
		wait = max(wait, (1-db.tokens)/l.dev.rate)
	}
	if wait > 0 {
		return time.Duration(wait * float64(time.Second))
	}
	hb.tokens--
	db.tokens--
	return 0
}

// prune drops, once a minute, the buckets that have filled up again: they hold nothing a new
// bucket would not.
func (l *ringLimits) prune(now time.Time) {
	if now.Sub(l.lastPrune) < time.Minute {
		return
	}
	l.lastPrune = now
	for key, b := range l.buckets {
		k := l.hash
		if key[0] == 'd' {
			k = l.dev
		}
		if b.tokens+now.Sub(b.last).Seconds()*k.rate >= k.burst {
			delete(l.buckets, key)
		}
	}
}
