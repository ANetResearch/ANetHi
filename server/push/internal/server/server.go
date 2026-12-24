// Package server is anet-push: the HTTP handlers a phone signs requests to, the mailbox watcher
// that turns "mail arrived for AID X" into coalesced wake pushes, and the sender.
//
// What the relay sees: AIDs, APNs tokens, and that a row appeared in a mailbox. What it never
// sees: message content (envelopes are sealed to the recipient, and the watcher never reads the
// payload column), the sender, or what the phone does after a wake.
package server

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"regexp"
	"sync"
	"sync/atomic"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/auth"
	"github.com/ANetResearch/ANetHi/server/push/internal/events"
	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
	"github.com/ANetResearch/ANetHi/server/push/internal/store"
)

// Sender is the APNs client as the server uses it.
type Sender interface {
	Send(ctx context.Context, n apns.Notification) apns.Result
}

// Config is what the operator sets.
type Config struct {
	// Service is the audience of every signature: the public URL path the relay answers at,
	// "hub.agentnetwork.org.cn/push" on the production host.
	Service string
	// Topic is the app's bundle id (apns-topic); Live Activity pushes append ".push-type.liveactivity".
	Topic string
	// WakeInterval is the least time between two silent wakes to one device. Apple: do not send
	// more than two or three background pushes an hour. A burst inside the interval becomes one
	// trailing wake.
	WakeInterval time.Duration
	// AlertInterval is the same for alert wakes (visible, so also a courtesy to the user).
	AlertInterval time.Duration
	// WakeTTL is how long APNs may hold a wake for an offline phone.
	WakeTTL time.Duration
	// WatchInterval is how often the hub mailbox is looked at.
	WatchInterval time.Duration
	// RetryBase is the first back-off after a 429 or 5xx; it grows by 4x, three tries in all.
	RetryBase time.Duration
	// MaxInflight bounds concurrent APNs requests.
	MaxInflight int
	// RequestRate and RequestBurst bound signed-endpoint requests per second, all callers together.
	RequestRate  float64
	RequestBurst int

	// Version is the build's version, reported on the admin health route.
	Version string
	// RingTTL is how long APNs may hold a ring push for an offline phone. It is the same for
	// every ring, so that the expiry tells nothing about the kind.
	RingTTL time.Duration
	// RingRate and RingBurst bound ring calls per second, all callers together. The limiter is
	// separate from that of the signed endpoints, so that ring calls never crowd out
	// registrations.
	RingRate  float64
	RingBurst int
	// RingHashBurst and RingHashEvery bound the ring calls for one ring token: a burst, then one
	// per RingHashEvery.
	RingHashBurst int
	RingHashEvery time.Duration
	// RingDeviceHour bounds the rings of one device per hour, all its Inboxes together.
	RingDeviceHour int
	// RingWait is how long a ring call waits for APNs (its retries included) before the relay
	// answers 502 and leaves the retry to the Inbox; below the Inbox's 10 s per attempt.
	RingWait time.Duration
}

// Defaults fills zero fields.
func (c *Config) Defaults() {
	if c.Topic == "" {
		c.Topic = "chat.anet.hi"
	}
	if c.WakeInterval == 0 {
		c.WakeInterval = 15 * time.Minute
	}
	if c.AlertInterval == 0 {
		c.AlertInterval = 60 * time.Second
	}
	if c.WakeTTL == 0 {
		c.WakeTTL = time.Hour
	}
	if c.WatchInterval == 0 {
		c.WatchInterval = time.Second
	}
	if c.RetryBase == 0 {
		c.RetryBase = time.Second
	}
	if c.MaxInflight == 0 {
		c.MaxInflight = 32
	}
	if c.RequestRate == 0 {
		c.RequestRate = 50
	}
	if c.RequestBurst == 0 {
		c.RequestBurst = 100
	}
	if c.Version == "" {
		c.Version = "dev"
	}
	if c.RingTTL == 0 {
		c.RingTTL = 4 * time.Hour
	}
	if c.RingRate == 0 {
		c.RingRate = 20
	}
	if c.RingBurst == 0 {
		c.RingBurst = 40
	}
	if c.RingHashBurst == 0 {
		c.RingHashBurst = 10
	}
	if c.RingHashEvery == 0 {
		c.RingHashEvery = 10 * time.Second
	}
	if c.RingDeviceHour == 0 {
		c.RingDeviceHour = 60
	}
	if c.RingWait == 0 {
		c.RingWait = 8 * time.Second
	}
}

// Server wires everything.
type Server struct {
	Cfg    Config
	Store  *store.Store
	Rings  *store.Rings
	Auth   *auth.Verifier
	APNs   Sender
	Source hubdb.Source // nil: no watcher
	Log    *log.Logger
	Now    func() time.Time

	disp    *dispatcher
	limiter *limiter
	// ringLimiter bounds ring calls (POST /push/v1/ring) of all callers together; ringLimits per
	// ring token and per device.
	ringLimiter *limiter
	ringLimits  *ringLimits
	health      health
	// recent holds, per AID, when the hub's event sink last reported mail for it, so that the
	// watcher (reconciliation, when the sink runs) does not wake a device a second time for the
	// same rows.
	recent recentEvents
}

// New returns a server; call Handler, AdminHandler and RunWatcher. rs is the ring store
// (ring.db).
func New(cfg Config, st *store.Store, rs *store.Rings, v *auth.Verifier, ap Sender, src hubdb.Source, lg *log.Logger) *Server {
	cfg.Defaults()
	if lg == nil {
		lg = log.Default()
	}
	v.Start()
	s := &Server{Cfg: cfg, Store: st, Rings: rs, Auth: v, APNs: ap, Source: src, Log: lg, Now: time.Now}
	s.limiter = newLimiter(cfg.RequestRate, cfg.RequestBurst)
	s.ringLimiter = newLimiter(cfg.RingRate, cfg.RingBurst)
	s.ringLimits = newRingLimits(cfg)
	s.disp = newDispatcher(s)
	return s
}

// Hash is the hashed prefix of an AID or token that logs may carry.
func Hash(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:4])
}

// ---- HTTP ----

// Handler serves the phone-facing API under /push/.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /push/v1/register", s.signed(auth.ActionRegister, s.hRegister))
	mux.HandleFunc("POST /push/v1/unregister", s.signed(auth.ActionUnregister, s.hUnregister))
	mux.HandleFunc("POST /push/v1/live-activity", s.signed(auth.ActionLiveActivity, s.hLiveActivity))
	mux.HandleFunc("POST /push/v1/ring", s.hRing) // unsigned: the Inbox proves itself with the ring token
	mux.HandleFunc("GET /push/healthz", s.hHealth)
	return mux
}

type signedFunc func(w http.ResponseWriter, r *http.Request, aid string, body []byte)

func (s *Server) signed(action string, h signedFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.limiter.allow(s.Now()) {
			writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many requests")
			return
		}
		aid, body, e := s.Auth.Verify(r.Context(), r, action)
		if e != nil {
			if e.Status >= 500 {
				s.Log.Printf("auth %s: %s", action, e.Reason)
			}
			writeErr(w, e.Status, e.Reason, e.Detail)
			return
		}
		h(w, r, aid, body)
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, status int, reason, detail string) {
	writeJSON(w, status, map[string]string{"error": detail, "reason": reason})
}

func decodeStrict(body []byte, v any) error {
	dec := json.NewDecoder(bytesReader(body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		return err
	}
	if dec.More() {
		return errors.New("trailing data after the JSON object")
	}
	return nil
}

// RegisterRequest is the body of POST /push/v1/register. rings are the hashes of the device's
// ring tokens, hex(SHA-256(T)), one for each ANet Inbox the phone wants rings from (two during a
// rotation of its secret): at most store.MaxRingsPerDevice distinct values. A registration
// without rings removes the device's rings.
type RegisterRequest struct {
	AID          string   `json:"aid"`
	APNsToken    string   `json:"apns_token"`
	Env          string   `json:"env"`
	Topics       []string `json:"topics"`
	LAStartToken string   `json:"la_start_token,omitempty"`
	Rings        []string `json:"rings,omitempty"`
}

// Features are the optional features this relay offers; the answer to a registration lists them.
var Features = []string{"ring"}

// validRings reports whether rings are at most store.MaxRingsPerDevice distinct ring hashes.
func validRings(rings []string) bool {
	if len(rings) > store.MaxRingsPerDevice {
		return false
	}
	seen := map[string]bool{}
	for _, h := range rings {
		if !store.ValidRingHash(h) || seen[h] {
			return false
		}
		seen[h] = true
	}
	return true
}

func (s *Server) hRegister(w http.ResponseWriter, r *http.Request, aid string, body []byte) {
	var req RegisterRequest
	if err := decodeStrict(body, &req); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	switch {
	case req.AID != aid:
		writeErr(w, http.StatusBadRequest, "aid_mismatch", "body aid is not the signer")
		return
	case !store.ValidToken(req.APNsToken):
		writeErr(w, http.StatusBadRequest, "bad_token", "apns_token must be lower-case hex, 64 to 512 characters")
		return
	case req.Env != store.EnvSandbox && req.Env != store.EnvProduction:
		writeErr(w, http.StatusBadRequest, "bad_env", "env is sandbox or production")
		return
	case req.LAStartToken != "" && !store.ValidToken(req.LAStartToken):
		writeErr(w, http.StatusBadRequest, "bad_token", "la_start_token must be lower-case hex")
		return
	case !validRings(req.Rings):
		writeErr(w, http.StatusBadRequest, "bad_ring", fmt.Sprintf("rings are at most %d distinct SHA-256 hashes in lower-case hex", store.MaxRingsPerDevice))
		return
	}
	d := store.Device{AID: aid, Token: req.APNsToken, Env: req.Env, LAStartToken: req.LAStartToken}
	topics := req.Topics
	if len(topics) == 0 {
		topics = []string{store.TopicWake}
	}
	for _, t := range topics {
		switch t {
		case store.TopicWake:
			d.Wake = true
		case store.TopicAlert:
			d.Alert = true
		default:
			writeErr(w, http.StatusBadRequest, "bad_topic", "topics are wake and alert")
			return
		}
	}
	if err := s.Store.PutDevice(r.Context(), d); err != nil {
		s.Log.Printf("register %s: %v", Hash(aid), err)
		writeErr(w, http.StatusInternalServerError, "store", "could not save the registration")
		return
	}
	taken, err := s.setRings(r.Context(), d, req.Rings)
	if err != nil {
		s.Log.Printf("register %s: rings: %v", Hash(aid), err)
		writeErr(w, http.StatusInternalServerError, "store", "could not save the rings")
		return
	}
	s.Log.Printf("register aid=%s token=%s env=%s wake=%t alert=%t rings=%d taken=%d", Hash(aid), Hash(d.Token), d.Env, d.Wake, d.Alert,
		len(req.Rings)-len(taken), len(taken))
	out := map[string]any{"ok": true, "features": Features}
	if len(taken) > 0 {
		out["rings_taken"] = taken
	}
	writeJSON(w, http.StatusOK, out)
}

// setRings makes rings the device's rings and follows the registration in ring.db: a token that
// moved from another AID, and devices dropped past store.MaxDevicesPerAID, lose their rings.
func (s *Server) setRings(ctx context.Context, d store.Device, rings []string) ([]string, error) {
	devs, err := s.Store.Devices(ctx, d.AID)
	if err != nil {
		return nil, err
	}
	tokens := make([]string, 0, len(devs))
	for _, dev := range devs {
		tokens = append(tokens, dev.Token)
	}
	if err := s.Rings.Follow(ctx, d.AID, d.Token, tokens); err != nil {
		return nil, err
	}
	return s.Rings.SetRings(ctx, d.AID, d.Token, rings)
}

// UnregisterRequest is the body of POST /push/v1/unregister. An empty apns_token removes every
// device and Live Activity of the AID.
type UnregisterRequest struct {
	AID       string `json:"aid"`
	APNsToken string `json:"apns_token,omitempty"`
}

func (s *Server) hUnregister(w http.ResponseWriter, r *http.Request, aid string, body []byte) {
	var req UnregisterRequest
	if err := decodeStrict(body, &req); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	if req.AID != aid {
		writeErr(w, http.StatusBadRequest, "aid_mismatch", "body aid is not the signer")
		return
	}
	if req.APNsToken != "" && !store.ValidToken(req.APNsToken) {
		writeErr(w, http.StatusBadRequest, "bad_token", "apns_token must be lower-case hex")
		return
	}
	n, err := s.Store.DeleteDevice(r.Context(), aid, req.APNsToken)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "store", "could not remove the registration")
		return
	}
	if _, err := s.Rings.DeleteDevice(r.Context(), aid, req.APNsToken); err != nil {
		writeErr(w, http.StatusInternalServerError, "store", "could not remove the rings")
		return
	}
	s.disp.forget(aid)
	s.Log.Printf("unregister aid=%s removed=%d", Hash(aid), n)
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "removed": n})
}

// MaxLiveActivityTTL is Apple's cap on a Live Activity: 8 hours active, 4 more on the lock screen.
const MaxLiveActivityTTL = 12 * time.Hour

var runIDRe = regexp.MustCompile(`^[A-Za-z0-9._-]{1,64}$`)

// LiveActivityRequest is the body of POST /push/v1/live-activity. ttl is seconds; 0 deletes the
// token. env defaults to the environment of the AID's newest device.
type LiveActivityRequest struct {
	AID         string `json:"aid"`
	RunID       string `json:"run_id"`
	UpdateToken string `json:"update_token"`
	TTL         int64  `json:"ttl"`
	Env         string `json:"env,omitempty"`
}

func (s *Server) hLiveActivity(w http.ResponseWriter, r *http.Request, aid string, body []byte) {
	var req LiveActivityRequest
	if err := decodeStrict(body, &req); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	switch {
	case req.AID != aid:
		writeErr(w, http.StatusBadRequest, "aid_mismatch", "body aid is not the signer")
		return
	case !runIDRe.MatchString(req.RunID):
		writeErr(w, http.StatusBadRequest, "bad_run_id", "run_id is 1 to 64 of A-Z a-z 0-9 . _ -")
		return
	case req.TTL < 0:
		writeErr(w, http.StatusBadRequest, "bad_ttl", "ttl is seconds, 0 deletes")
		return
	}
	if req.TTL == 0 {
		if err := s.Store.DeleteLiveActivity(r.Context(), aid, req.RunID); err != nil {
			writeErr(w, http.StatusInternalServerError, "store", "could not remove the token")
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
		return
	}
	if !store.ValidToken(req.UpdateToken) {
		writeErr(w, http.StatusBadRequest, "bad_token", "update_token must be lower-case hex")
		return
	}
	env := req.Env
	if env == "" {
		devs, err := s.Store.Devices(r.Context(), aid)
		if err != nil || len(devs) == 0 {
			writeErr(w, http.StatusConflict, "no_device", "register a device first, or pass env")
			return
		}
		env = devs[len(devs)-1].Env
	}
	if env != store.EnvSandbox && env != store.EnvProduction {
		writeErr(w, http.StatusBadRequest, "bad_env", "env is sandbox or production")
		return
	}
	ttl := min(time.Duration(req.TTL)*time.Second, MaxLiveActivityTTL)
	la := store.LiveActivity{AID: aid, RunID: req.RunID, Token: req.UpdateToken, Env: env, ExpiresAt: s.Now().Add(ttl)}
	if err := s.Store.PutLiveActivity(r.Context(), la); err != nil {
		writeErr(w, http.StatusInternalServerError, "store", "could not save the token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

// ---- health ----

type health struct {
	mu          sync.Mutex
	watcher     string // "", "ok", "schema-refused", "error"
	watcherNote string
	lastTick    time.Time
	cursor      int64
	apnsOK      time.Time
	apnsErr     string
	apnsErrAt   time.Time
	sent        atomic.Int64
	dead        atomic.Int64
	dropped     atomic.Int64
	// ring calls: accepted (202), unknown (404 unknown_ring), limited (429), refused (400) and
	// failed (APNs did not take the push: 502)
	ringsAccepted atomic.Int64
	ringsUnknown  atomic.Int64
	ringsLimited  atomic.Int64
	ringsRefused  atomic.Int64
	ringsFailed   atomic.Int64
	// events is the hub's event sink while it is read (datagrams taken and refused).
	events *events.Listener
}

func (h *health) setWatcher(state, note string, now time.Time) {
	h.mu.Lock()
	h.watcher, h.watcherNote, h.lastTick = state, note, now
	h.mu.Unlock()
}

// report is the relay's health: whether it is ok, and the full object of the admin route.
func (s *Server) report() (map[string]any, bool) {
	h := &s.health
	h.mu.Lock()
	out := map[string]any{
		"service": "anet-push",
		"watcher": h.watcher,
		"sent":    h.sent.Load(),
		"dead":    h.dead.Load(),
		"dropped": h.dropped.Load(),
	}
	if h.watcherNote != "" {
		out["watcher_note"] = h.watcherNote
	}
	if h.events != nil {
		out["events"] = map[string]int64{"taken": h.events.Received(), "refused": h.events.Refused()}
	}
	if !h.lastTick.IsZero() {
		out["watcher_age_s"] = int(s.Now().Sub(h.lastTick).Seconds())
	}
	if h.apnsErr != "" && h.apnsErrAt.After(h.apnsOK) {
		out["apns_last_error"] = h.apnsErr
	}
	ok := true
	if s.Source != nil && (h.watcher != "ok" || s.Now().Sub(h.lastTick) > 30*s.Cfg.WatchInterval+10*time.Second) {
		ok = false
	}
	if h.apnsErr != "" && h.apnsErrAt.After(h.apnsOK) && (h.apnsErr == "InvalidProviderToken" || h.apnsErr == "MissingProviderToken" || h.apnsErr == "BadTopic" || h.apnsErr == "TopicDisallowed") {
		ok = false
	}
	h.mu.Unlock()
	out["ok"] = ok
	return out, ok
}

// hHealth is the public health route, which nginx passes without access control: it answers
// only {"ok":bool} (503 when not ok). Counters would give anyone a timeline of push activity,
// and with rings a timeline of the owner's announced events; they are on the admin route.
func (s *Server) hHealth(w http.ResponseWriter, r *http.Request) {
	_, ok := s.report()
	status := http.StatusOK
	if !ok {
		status = http.StatusServiceUnavailable
	}
	writeJSON(w, status, map[string]any{"ok": ok})
}

// hAdminHealth is GET /internal/v1/health on the admin socket: the full health object, the
// version, the features and the ring counters, with the public route's status codes.
func (s *Server) hAdminHealth(w http.ResponseWriter, r *http.Request) {
	out, ok := s.report()
	h := &s.health
	out["version"] = s.Cfg.Version
	out["features"] = Features
	out["rings_accepted"] = h.ringsAccepted.Load()
	out["rings_unknown"] = h.ringsUnknown.Load()
	out["rings_limited"] = h.ringsLimited.Load()
	out["rings_refused"] = h.ringsRefused.Load()
	out["rings_failed"] = h.ringsFailed.Load()
	status := http.StatusOK
	if !ok {
		status = http.StatusServiceUnavailable
	}
	writeJSON(w, status, out)
}

func (h *health) apnsResult(res apns.Result, now time.Time) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if res.OK() {
		h.apnsOK = now
		return
	}
	switch {
	case res.Err != nil:
		h.apnsErr = "network"
	case res.Reason != "":
		h.apnsErr = res.Reason
	default:
		h.apnsErr = fmt.Sprintf("http_%d", res.Status)
	}
	h.apnsErrAt = now
}

// ---- rate limit ----

type limiter struct {
	mu     sync.Mutex
	rate   float64
	burst  float64
	tokens float64
	last   time.Time
}

func newLimiter(rate float64, burst int) *limiter {
	return &limiter{rate: rate, burst: float64(burst), tokens: float64(burst)}
}

func (l *limiter) allow(now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if !l.last.IsZero() {
		l.tokens = min(l.burst, l.tokens+now.Sub(l.last).Seconds()*l.rate)
	}
	l.last = now
	if l.tokens < 1 {
		return false
	}
	l.tokens--
	return true
}
