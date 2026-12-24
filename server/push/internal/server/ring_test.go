package server

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/identity/identitytest"
	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/auth"
)

// ringVectors are the Inbox's contract vectors of the feature ring (contract/vectors/ring.json
// of ANet Inbox 0.4.1), copied byte for byte.
type ringVectors struct {
	Secrets []struct {
		Name      string `json:"name"`
		Token     string `json:"token"`
		TokenHash string `json:"token_hash"`
	} `json:"secrets"`
	Call struct {
		Seal string `json:"seal"`
		Text string `json:"text"`
	} `json:"call"`
}

func loadRingVectors(t *testing.T) ringVectors {
	t.Helper()
	b, err := os.ReadFile("testdata/ring-vectors.json")
	if err != nil {
		t.Fatal(err)
	}
	var v ringVectors
	if err := json.Unmarshal(b, &v); err != nil {
		t.Fatal(err)
	}
	return v
}

// a ring of a test: a ring token, its hash, and a call with a random sealed body.
type testRing struct {
	token []byte
	hash  string
}

func newTestRing() testRing {
	tok := make([]byte, 32)
	rand.Read(tok)
	return testRing{token: tok, hash: RingHash(tok)}
}

func randB64(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

func (tr testRing) call() map[string]any {
	return map[string]any{"v": 1, "token": base64.RawURLEncoding.EncodeToString(tr.token), "body": randB64(1564), "collapse": randB64(16)}
}

// ring posts a ring call (unsigned) and returns the status, the answer and the response headers.
func (r *rig) ring(body any) (int, map[string]any, http.Header) {
	r.t.Helper()
	var raw []byte
	switch b := body.(type) {
	case string:
		raw = []byte(b)
	default:
		raw, _ = json.Marshal(b)
	}
	req := httptest.NewRequest(http.MethodPost, "/push/v1/ring", strings.NewReader(string(raw)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.h.ServeHTTP(w, req)
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out, w.Header()
}

// agent adds another AID the relay's hub knows.
func (r *rig) agent() *identity.Controller {
	r.t.Helper()
	c, err := identitytest.Agent()
	if err != nil {
		r.t.Fatal(err)
	}
	raw, _ := identity.MarshalKEL(c.KEL())
	k := r.srv.Auth.KELs.(*kels)
	k.mu.Lock()
	k.kels[c.AID()] = raw
	k.mu.Unlock()
	return c
}

func (r *rig) registerAs(c *identity.Controller, body map[string]any) map[string]any {
	r.t.Helper()
	b := map[string]any{"aid": c.AID(), "apns_token": tokA, "env": "sandbox", "topics": []string{"wake"}}
	for k, v := range body {
		b[k] = v
	}
	code, out := r.callAs(c, auth.ActionRegister, "/push/v1/register", b)
	if code != 200 {
		r.t.Fatalf("register: %d %v", code, out)
	}
	return out
}

func (r *rig) ringsOf(aid, token string) []string {
	r.t.Helper()
	got, err := r.rs.RingsOf(context.Background(), aid, token)
	if err != nil {
		r.t.Fatal(err)
	}
	return got
}

func same(a, b []string) bool { return strings.Join(a, ",") == strings.Join(b, ",") }

func sorted2(a, b string) []string {
	if a > b {
		a, b = b, a
	}
	return []string{a, b}
}

// ---- registration ----

func TestRegisterWithRings(t *testing.T) {
	r := newRig(t, nil)
	h1, h2, h3 := newTestRing().hash, newTestRing().hash, newTestRing().hash
	out := r.registerAs(r.c, map[string]any{"rings": []string{h1, h2}})
	if f, _ := out["features"].([]any); len(f) != 1 || f[0] != "ring" || out["ok"] != true {
		t.Fatalf("answer %v", out)
	}
	if _, has := out["rings_taken"]; has {
		t.Fatalf("rings_taken without a conflict: %v", out)
	}
	if got := r.ringsOf(r.c.AID(), tokA); !same(got, sorted2(h1, h2)) {
		t.Fatalf("rings %v", got)
	}
	// the set is replaced exactly
	r.registerAs(r.c, map[string]any{"rings": []string{h2, h3}})
	if got := r.ringsOf(r.c.AID(), tokA); !same(got, sorted2(h2, h3)) {
		t.Fatalf("rings after the replacement %v", got)
	}
	if _, _, ok, _ := r.rs.Lookup(context.Background(), h1); ok {
		t.Fatal("a ring the device no longer names is still looked up")
	}
	// a registration without rings removes them; the answer still lists the feature
	out = r.registerAs(r.c, nil)
	if got := r.ringsOf(r.c.AID(), tokA); len(got) != 0 {
		t.Fatalf("rings after a registration without rings %v", got)
	}
	if f, _ := out["features"].([]any); len(f) != 1 {
		t.Fatalf("answer %v", out)
	}
}

func TestRegisterRingsValidation(t *testing.T) {
	r := newRig(t, nil)
	h := newTestRing().hash
	nine := make([]string, 9)
	for i := range nine {
		nine[i] = newTestRing().hash
	}
	for name, rings := range map[string][]string{
		"nine":       nine,
		"duplicate":  {h, h},
		"upper case": {strings.ToUpper(h)},
		"short":      {h[:63]},
		"long":       {h + "0"},
		"not hex":    {"g" + h[1:]},
		"empty":      {""},
	} {
		code, out := r.call("/push/v1/register", map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox", "rings": rings})
		if code != 400 || out["reason"] != "bad_ring" {
			t.Errorf("%s: %d %v", name, code, out)
		}
	}
	// a ring that is not a list is not a registration
	if code, out := r.call("/push/v1/register", map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox", "rings": h}); code != 400 || out["reason"] != "bad_body" {
		t.Errorf("rings as a string: %d %v", code, out)
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); ok {
		t.Fatal("a refused registration left a device")
	}
	if n, _ := r.rs.Count(context.Background()); n != 0 {
		t.Fatalf("a refused registration left %d rings", n)
	}
	// eight are accepted
	r.registerAs(r.c, map[string]any{"rings": nine[:8]})
	if got := r.ringsOf(r.c.AID(), tokA); len(got) != 8 {
		t.Fatalf("%d rings", len(got))
	}
}

func TestRingMovesBetweenTokensOfOneAID(t *testing.T) {
	r := newRig(t, nil)
	h := newTestRing().hash
	r.registerAs(r.c, map[string]any{"rings": []string{h}})
	// the app got a new APNs token and registers the same hash under it
	out := r.registerAs(r.c, map[string]any{"apns_token": tokB, "rings": []string{h}})
	if _, has := out["rings_taken"]; has {
		t.Fatalf("the same AID's own ring was reported taken: %v", out)
	}
	if aid, tok, ok, _ := r.rs.Lookup(context.Background(), h); !ok || aid != r.c.AID() || tok != tokB {
		t.Fatalf("lookup %s %s %v", aid, tok, ok)
	}
	if got := r.ringsOf(r.c.AID(), tokA); len(got) != 0 {
		t.Fatalf("the old token kept %v", got)
	}
}

func TestRingOfAnotherAIDStaysWithIt(t *testing.T) {
	r := newRig(t, nil)
	other := r.agent()
	h, h2 := newTestRing().hash, newTestRing().hash
	r.registerAs(r.c, map[string]any{"rings": []string{h}})
	out := r.registerAs(other, map[string]any{"apns_token": tokB, "rings": []string{h2, h}})
	taken, _ := out["rings_taken"].([]any)
	if len(taken) != 1 || taken[0] != h || out["ok"] != true {
		t.Fatalf("answer %v", out)
	}
	if aid, tok, ok, _ := r.rs.Lookup(context.Background(), h); !ok || aid != r.c.AID() || tok != tokA {
		t.Fatalf("the ring moved to another AID: %s %s %v", aid, tok, ok)
	}
	// the registration itself and the device's other ring stand
	if got := r.ringsOf(other.AID(), tokB); !same(got, []string{h2}) {
		t.Fatalf("other's rings %v", got)
	}
	if ok, _ := r.st.HasAID(context.Background(), other.AID()); !ok {
		t.Fatal("the registration was lost")
	}
}

func TestRingsFollowTheDevice(t *testing.T) {
	r := newRig(t, nil)
	ctx := context.Background()
	ha, hb := newTestRing().hash, newTestRing().hash
	r.registerAs(r.c, map[string]any{"rings": []string{ha}})
	r.registerAs(r.c, map[string]any{"apns_token": tokB, "rings": []string{hb}})

	// unregister one token: its rings go, the other's stay
	if code, out := r.callAs(r.c, auth.ActionUnregister, "/push/v1/unregister", map[string]any{"aid": r.c.AID(), "apns_token": tokA}); code != 200 {
		t.Fatalf("%d %v", code, out)
	}
	if _, _, ok, _ := r.rs.Lookup(ctx, ha); ok {
		t.Fatal("unregistering a token kept its ring")
	}
	if _, _, ok, _ := r.rs.Lookup(ctx, hb); !ok {
		t.Fatal("unregistering one token removed another's ring")
	}
	// unregister the AID: everything goes
	r.callAs(r.c, auth.ActionUnregister, "/push/v1/unregister", map[string]any{"aid": r.c.AID()})
	if n, _ := r.rs.Count(ctx); n != 0 {
		t.Fatalf("%d rings after unregistering the AID", n)
	}

	// a token that moves to another AID loses the rings its former AID registered
	r.registerAs(r.c, map[string]any{"rings": []string{ha}})
	other := r.agent()
	r.registerAs(other, nil) // same APNs token tokA: the install changed hands
	if _, _, ok, _ := r.rs.Lookup(ctx, ha); ok {
		t.Fatal("a ring of a moved token stayed with its former AID")
	}

	// devices dropped past the device limit lose their rings
	h0 := newTestRing().hash
	toks := []string{strings.Repeat("01", 32), strings.Repeat("02", 32), strings.Repeat("03", 32), strings.Repeat("04", 32), strings.Repeat("05", 32), strings.Repeat("06", 32)}
	r.registerAs(r.c, map[string]any{"apns_token": toks[0], "rings": []string{h0}})
	for _, tk := range toks[1:] {
		time.Sleep(2 * time.Millisecond)
		r.registerAs(r.c, map[string]any{"apns_token": tk})
	}
	if _, _, ok, _ := r.rs.Lookup(ctx, h0); ok {
		t.Fatal("a device dropped past the limit kept its ring")
	}
}

// ---- the ring call ----

// The Inbox's vector call, sent to a relay that holds the vector token's hash: 202, and exactly
// the push of design 3.7.
func TestRingCallOfTheContractVector(t *testing.T) {
	v := loadRingVectors(t)
	tok, err := base64.RawURLEncoding.DecodeString(v.Secrets[0].Token)
	if err != nil || RingHash(tok) != v.Secrets[0].TokenHash {
		t.Fatalf("the relay's hash of the vector token is not the vector's token_hash: %v", err)
	}
	var call RingRequest
	if err := json.Unmarshal([]byte(v.Call.Text), &call); err != nil {
		t.Fatal(err)
	}
	r := newRig(t, nil)
	r.registerAs(r.c, map[string]any{"env": "production", "rings": []string{v.Secrets[0].TokenHash}})
	before := time.Now()
	code, out, _ := r.ring(v.Call.Text)
	if code != 202 || out["ok"] != true || len(out) != 1 {
		t.Fatalf("%d %v", code, out)
	}
	got := r.apns.all()
	if len(got) != 1 {
		t.Fatalf("%d pushes", len(got))
	}
	n := got[0]
	if n.PushType != apns.TypeAlert || n.Priority != 10 || n.Topic != "chat.anet.hi" || n.CollapseID != call.Collapse ||
		n.Env != "production" || n.Token != tokA {
		t.Fatalf("%+v", n)
	}
	if exp := n.Expiration.Sub(before); exp < 4*time.Hour-time.Minute || exp > 4*time.Hour+time.Minute {
		t.Fatalf("expiration in %v, want 4 h", exp)
	}
	want := `{"anet":{"c":"` + call.Collapse + `","s":"` + call.Body + `","v":1},"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},` +
		`"content-available":1,"interruption-level":"time-sensitive","mutable-content":1,"sound":"default","thread-id":"anet"}}`
	if string(n.Payload) != want {
		t.Fatalf("payload\n%s\nwant\n%s", n.Payload, want)
	}
	if len(n.Payload) > 4096 {
		t.Fatalf("payload %d bytes", len(n.Payload))
	}
	for _, s := range []string{r.c.AID(), tokA, call.Token, v.Secrets[0].TokenHash} {
		if strings.Contains(string(n.Payload), s) {
			t.Fatalf("the payload names %.10s...", s)
		}
	}
}

func TestRingRefusals(t *testing.T) {
	r := newRig(t, nil)
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	tok := base64.RawURLEncoding.EncodeToString(tr.token)
	good := tr.call()
	with := func(k string, v any) map[string]any {
		m := map[string]any{}
		for a, b := range good {
			m[a] = b
		}
		if v == nil {
			delete(m, k)
		} else {
			m[k] = v
		}
		return m
	}
	// a token whose last character carries bits a canonical encoding leaves zero
	last := tok[len(tok)-1]
	alt := strings.IndexByte("AEIMQUYcgkosw048", last) // canonical endings of 32 bytes
	var nonCanon string
	if alt >= 0 {
		nonCanon = tok[:len(tok)-1] + string("BFJNRVZdhlptx159"[alt])
	}
	padded := base64.URLEncoding.EncodeToString(tr.token)
	cases := map[string]struct {
		body   any
		reason string
	}{
		"not JSON":          {`not json`, ReasonBadBody},
		"empty":             {``, ReasonBadBody},
		"array":             {`[]`, ReasonBadBody},
		"unknown member":    {with("aid", "x"), ReasonBadBody},
		"trailing data":     {`{"v":1}{"v":1}`, ReasonBadBody},
		"no v":              {with("v", nil), ReasonBadBody},
		"v 2":               {with("v", 2), ReasonBadBody},
		"v as text":         {with("v", "1"), ReasonBadBody},
		"over 4 KiB":        {with("collapse", strings.Repeat("A", 4096)), ReasonBadBody},
		"no token":          {with("token", nil), ReasonBadToken},
		"short token":       {with("token", tok[:42]), ReasonBadToken},
		"long token":        {with("token", tok+"A"), ReasonBadToken},
		"padded token":      {with("token", padded), ReasonBadToken},
		"std alphabet":      {with("token", strings.Repeat("+", 43)), ReasonBadToken},
		"token with space":  {with("token", " "+tok[1:]), ReasonBadToken},
		"no body":           {with("body", nil), ReasonBadRingBody},
		"short body":        {with("body", randB64(1563)), ReasonBadRingBody},
		"long body":         {with("body", randB64(1565)), ReasonBadRingBody},
		"body newline":      {with("body", good["body"].(string)[:2085]+"\n"), ReasonBadRingBody},
		"no collapse":       {with("collapse", nil), ReasonBadCollapse},
		"short collapse":    {with("collapse", randB64(15)), ReasonBadCollapse},
		"collapse not b64":  {with("collapse", strings.Repeat("*", 22)), ReasonBadCollapse},
		"collapse as token": {with("collapse", tok), ReasonBadCollapse},
	}
	if nonCanon != "" {
		cases["non-canonical token"] = struct {
			body   any
			reason string
		}{with("token", nonCanon), ReasonBadToken}
	}
	for name, tc := range cases {
		code, out, _ := r.ring(tc.body)
		if code != 400 || out["reason"] != tc.reason {
			t.Errorf("%s: %d %v, want 400 %s", name, code, out, tc.reason)
		}
	}
	if n := len(r.apns.all()); n != 0 {
		t.Fatalf("%d pushes from refused calls", n)
	}
	if code, out, _ := r.ring(good); code != 202 {
		t.Fatalf("the good call: %d %v", code, out)
	}
	_, h := r.adminHealth()
	if h["rings_refused"] != float64(len(cases)) || h["rings_accepted"] != float64(1) {
		t.Fatalf("counters %v", h)
	}
	// GET is not a ring call
	w := httptest.NewRecorder()
	r.h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/push/v1/ring", nil))
	if w.Code != http.StatusMethodNotAllowed {
		t.Fatalf("GET %d", w.Code)
	}
}

func TestRingUnknown(t *testing.T) {
	r := newRig(t, nil)
	code, out, _ := r.ring(newTestRing().call())
	if code != 404 || out["reason"] != ReasonUnknownRing {
		t.Fatalf("%d %v", code, out)
	}
	// a ring whose device row went (push.db changed apart from ring.db) is unknown, and dropped
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	r.st.DeleteDevice(context.Background(), r.c.AID(), tokA)
	if code, out, _ := r.ring(tr.call()); code != 404 || out["reason"] != ReasonUnknownRing {
		t.Fatalf("%d %v", code, out)
	}
	if _, _, ok, _ := r.rs.Lookup(context.Background(), tr.hash); ok {
		t.Fatal("the orphan ring was kept")
	}
	if n := len(r.apns.all()); n != 0 {
		t.Fatalf("%d pushes", n)
	}
	if _, h := r.adminHealth(); h["rings_unknown"] != float64(2) {
		t.Fatalf("counters %v", h)
	}
}

// The ring endpoint has a limiter of its own: exhausting it leaves registrations alone, and
// exhausting the signed endpoints' limiter leaves rings alone.
func TestRingHasItsOwnLimiter(t *testing.T) {
	r := newRig(t, func(c *Config) { c.RingRate, c.RingBurst = 0.001, 2; c.RequestRate, c.RequestBurst = 0.001, 3 })
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	for i := 0; i < 2; i++ {
		if code, out, _ := r.ring(tr.call()); code != 202 {
			t.Fatalf("ring %d: %d %v", i, code, out)
		}
	}
	code, out, hdr := r.ring(tr.call())
	if code != 429 || out["reason"] != ReasonRateLimited || hdr.Get("Retry-After") == "" {
		t.Fatalf("third ring: %d %v %v", code, out, hdr)
	}
	// registrations still pass (two of the three signed requests are left)
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	// now the signed limiter is spent; rings are refused only by their own
	if code, _ := r.call("/push/v1/register", map[string]any{}); code != 429 {
		t.Fatalf("signed limiter: %d", code)
	}
	r2 := newRig(t, func(c *Config) { c.RequestRate, c.RequestBurst = 0.001, 1 })
	tr2 := newTestRing()
	r2.registerAs(r2.c, map[string]any{"rings": []string{tr2.hash}})
	if code, _ := r2.call("/push/v1/register", map[string]any{}); code != 429 {
		t.Fatalf("signed limiter not spent: %d", code)
	}
	if code, out, _ := r2.ring(tr2.call()); code != 202 {
		t.Fatalf("a ring after the signed limiter was spent: %d %v", code, out)
	}
}

func TestRingLimitPerToken(t *testing.T) {
	r := newRig(t, func(c *Config) { c.RingHashBurst, c.RingHashEvery = 2, time.Hour })
	tr, other := newTestRing(), newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash, other.hash}})
	for i := 0; i < 2; i++ {
		if code, out, _ := r.ring(tr.call()); code != 202 {
			t.Fatalf("ring %d: %d %v", i, code, out)
		}
	}
	code, out, hdr := r.ring(tr.call())
	if code != 429 || out["reason"] != ReasonRateLimited {
		t.Fatalf("%d %v", code, out)
	}
	if s, _ := strconv.Atoi(hdr.Get("Retry-After")); s < 3500 || s > 3600 {
		t.Fatalf("Retry-After %q, want about an hour", hdr.Get("Retry-After"))
	}
	// another Inbox of the same phone still rings
	if code, out, _ := r.ring(other.call()); code != 202 {
		t.Fatalf("another ring token: %d %v", code, out)
	}
	if n := len(r.apns.all()); n != 3 {
		t.Fatalf("%d pushes", n)
	}
	if _, h := r.adminHealth(); h["rings_limited"] != float64(1) {
		t.Fatalf("counters %v", h)
	}
}

func TestRingLimitPerDevice(t *testing.T) {
	r := newRig(t, func(c *Config) { c.RingDeviceHour = 3 })
	a, b := newTestRing(), newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{a.hash, b.hash}})
	for i, tr := range []testRing{a, b, a} {
		if code, out, _ := r.ring(tr.call()); code != 202 {
			t.Fatalf("ring %d: %d %v", i, code, out)
		}
	}
	code, _, hdr := r.ring(b.call())
	if code != 429 {
		t.Fatalf("fourth ring of the device: %d", code)
	}
	if s, _ := strconv.Atoi(hdr.Get("Retry-After")); s < 1100 || s > 1200 {
		t.Fatalf("Retry-After %q, want about 20 minutes (3 an hour)", hdr.Get("Retry-After"))
	}
	// another device of the same AID has its own budget
	c := newTestRing()
	r.registerAs(r.c, map[string]any{"apns_token": tokB, "rings": []string{c.hash}})
	if code, out, _ := r.ring(c.call()); code != 202 {
		t.Fatalf("another device: %d %v", code, out)
	}
}

func TestRingLimitsRefill(t *testing.T) {
	l := newRingLimits(Config{RingHashBurst: 1, RingHashEvery: 10 * time.Second, RingDeviceHour: 60})
	now := time.Unix(1000, 0)
	if w := l.take("h", "d", now); w != 0 {
		t.Fatal(w)
	}
	if w := l.take("h", "d", now.Add(time.Second)); w < 8500*time.Millisecond || w > 9500*time.Millisecond {
		t.Fatalf("wait %v", w)
	}
	// a refused call takes nothing from the device's bucket
	if w := l.take("h2", "d", now.Add(time.Second)); w != 0 {
		t.Fatal(w)
	}
	if w := l.take("h", "d", now.Add(11*time.Second)); w != 0 {
		t.Fatalf("refilled: %v", w)
	}
	// full buckets are pruned after a minute
	l.take("x", "y", now.Add(2*time.Hour))
	if len(l.buckets) != 2 {
		t.Fatalf("%d buckets after the prune", len(l.buckets))
	}
}

// A ring cancels the device's pending trailing wake and counts as its latest push: the next
// silent push comes at least a wake interval after the ring.
func TestRingCancelsTheTrailingWake(t *testing.T) {
	r := newRig(t, func(c *Config) { c.WakeInterval = 400 * time.Millisecond })
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	r.notify() // sent at once
	r.notify() // a trailing wake is armed for the interval's end
	r.apns.waitFor(t, 1)
	if code, out, _ := r.ring(tr.call()); code != 202 {
		t.Fatalf("%d %v", code, out)
	}
	time.Sleep(600 * time.Millisecond)
	got := r.apns.all()
	if len(got) != 2 || got[0].PushType != apns.TypeBackground || got[1].PushType != apns.TypeAlert {
		t.Fatalf("pushes %+v: the trailing wake was not cancelled", got)
	}
	// mail inside the interval after a ring: the wake waits for the interval's end
	r2 := newRig(t, func(c *Config) { c.WakeInterval = 400 * time.Millisecond })
	tr2 := newTestRing()
	r2.registerAs(r2.c, map[string]any{"rings": []string{tr2.hash}})
	if code, _, _ := r2.ring(tr2.call()); code != 202 {
		t.Fatal(code)
	}
	rang := time.Now()
	r2.notify()
	time.Sleep(150 * time.Millisecond)
	if n := len(r2.apns.all()); n != 1 {
		t.Fatalf("%d pushes: a silent push followed the ring at once", n)
	}
	r2.apns.waitFor(t, 2)
	if d := time.Since(rang); d < 350*time.Millisecond {
		t.Fatalf("the silent push came %v after the ring, want the wake interval", d)
	}
	if got := r2.apns.all()[1]; got.PushType != apns.TypeBackground {
		t.Fatalf("%+v", got)
	}
}

// Rings are not coalesced: each is an event of its own.
func TestRingsAreNotCoalesced(t *testing.T) {
	r := newRig(t, nil)
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"topics": []string{"wake", "alert"}, "rings": []string{tr.hash}})
	for i := 0; i < 3; i++ {
		if code, _, _ := r.ring(tr.call()); code != 202 {
			t.Fatal(code)
		}
	}
	got := r.apns.all()
	if len(got) != 3 {
		t.Fatalf("%d pushes for 3 rings", len(got))
	}
	if got[0].CollapseID == got[1].CollapseID {
		t.Fatal("collapse values of different calls are the same")
	}
}

func TestRingToADeadTokenIsUnknown(t *testing.T) {
	r := newRig(t, nil)
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: 410, Reason: "Unregistered"} }
	if code, out, _ := r.ring(tr.call()); code != 404 || out["reason"] != ReasonUnknownRing {
		t.Fatalf("%d %v", code, out)
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); ok {
		t.Fatal("the dead token was kept")
	}
	if n, _ := r.rs.Count(context.Background()); n != 0 {
		t.Fatal("the dead token's rings were kept")
	}
	// a dead token found by a wake removes its rings too
	r2 := newRig(t, nil)
	tr2 := newTestRing()
	r2.registerAs(r2.c, map[string]any{"rings": []string{tr2.hash}})
	r2.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: 400, Reason: "BadDeviceToken"} }
	r2.notify()
	waitFor(t, func() bool { n, _ := r2.rs.Count(context.Background()); return n == 0 })
}

func TestRingWhenAPNsFails(t *testing.T) {
	r := newRig(t, func(c *Config) { c.RingWait = 200 * time.Millisecond })
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	r.apns.reply = func(apns.Notification, int) apns.Result {
		return apns.Result{Status: 503, Reason: "ServiceUnavailable"}
	}
	code, out, _ := r.ring(tr.call())
	if code != 502 || out["reason"] != ReasonAPNs {
		t.Fatalf("%d %v", code, out)
	}
	if n := len(r.apns.all()); n != 3 {
		t.Fatalf("%d attempts", n)
	}
	// a permanent refusal is not retried, leaves the device, and is answered with a 4xx, so
	// that the Inbox drops the call at once (and sends its hub wake) instead of retrying it
	r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: 400, Reason: "PayloadTooLarge"} }
	if code, out, _ := r.ring(tr.call()); code != 400 || out["reason"] != ReasonAPNsRefused {
		t.Fatalf("%d %v", code, out)
	}
	if n := len(r.apns.all()); n != 4 {
		t.Fatalf("%d attempts", n)
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); !ok {
		t.Fatal("device removed for a refusal")
	}
	if _, h := r.adminHealth(); h["rings_failed"] != float64(2) {
		t.Fatalf("counters %v", h)
	}
	// every refusal that cannot succeed later is a 4xx; 429 and 5xx stay 502
	for _, c := range []struct {
		status int
		reason string
		want   int
	}{
		{400, "BadCollapseId", 400}, {400, "BadExpirationDate", 400}, {400, "BadPriority", 400},
		{403, "InvalidProviderToken", 400}, {413, "PayloadTooLarge", 400},
		{429, "TooManyRequests", 502}, {500, "InternalServerError", 502},
	} {
		r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: c.status, Reason: c.reason} }
		code, out, _ := r.ring(tr.call())
		if code != c.want || (c.want == 400 && out["reason"] != ReasonAPNsRefused) || (c.want == 502 && out["reason"] != ReasonAPNs) {
			t.Fatalf("APNs %d %s: %d %v", c.status, c.reason, code, out)
		}
	}
	// APNs that does not answer within the wait: 502, not a hung call
	r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Err: errors.New("connection reset")} }
	start := time.Now()
	if code, _, _ := r.ring(tr.call()); code != 502 {
		t.Fatal(code)
	}
	if d := time.Since(start); d > time.Second {
		t.Fatalf("the call took %v", d)
	}
}

func TestRingLogsCarryNoSecrets(t *testing.T) {
	var buf lockedBuf
	r := newRig(t, nil)
	r.srv.Log = newLogger(&buf)
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	call := tr.call()
	if code, _, _ := r.ring(call); code != 202 {
		t.Fatal(code)
	}
	r.ring(newTestRing().call()) // unknown
	r.st.DeleteDevice(context.Background(), r.c.AID(), tokA)
	r.ring(call) // orphan
	out := buf.String()
	if !strings.Contains(out, "ring ") || !strings.Contains(out, Hash(tr.hash)) {
		t.Fatalf("no hashed ring line:\n%s", out)
	}
	for _, s := range []string{r.c.AID(), tokA, call["token"].(string), call["body"].(string)[:40], call["collapse"].(string), tr.hash} {
		if strings.Contains(out, s) {
			t.Fatalf("log names %.12s...:\n%s", s, out)
		}
	}
}

// A ring that APNs does not accept leaves the device's wakes as they were: the trailing wake it
// stopped is sent after all, and the next silent push is not held back by the failed ring.
func TestFailedRingKeepsTheWakes(t *testing.T) {
	for _, c := range []struct {
		name   string
		status int
		reason string
		code   int
	}{
		{"refused", 400, "BadCollapseId", 400},
		{"failing", 503, "ServiceUnavailable", 502},
	} {
		t.Run(c.name, func(t *testing.T) {
			fail := func(n apns.Notification, _ int) apns.Result {
				if n.PushType == apns.TypeAlert {
					return apns.Result{Status: c.status, Reason: c.reason}
				}
				return apns.Result{Status: 200}
			}
			// a trailing wake armed before the ring is still sent at the interval's end
			r := newRig(t, func(cfg *Config) { cfg.WakeInterval = 400 * time.Millisecond; cfg.RingWait = 300 * time.Millisecond })
			r.apns.reply = fail
			tr := newTestRing()
			r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
			r.notify() // sent at once
			r.notify() // a trailing wake is armed for the interval's end
			r.apns.waitFor(t, 1)
			if code, out, _ := r.ring(tr.call()); code != c.code {
				t.Fatalf("%d %v", code, out)
			}
			time.Sleep(700 * time.Millisecond)
			if n := countType(r.apns.all(), apns.TypeBackground); n != 2 {
				t.Fatalf("%d silent pushes: the failed ring took the trailing wake", n)
			}

			// after a failed ring the next mail is woken at once, not a wake interval later
			r2 := newRig(t, func(cfg *Config) { cfg.WakeInterval = 400 * time.Millisecond; cfg.RingWait = 300 * time.Millisecond })
			r2.apns.reply = fail
			tr2 := newTestRing()
			r2.registerAs(r2.c, map[string]any{"rings": []string{tr2.hash}})
			if code, _, _ := r2.ring(tr2.call()); code != c.code {
				t.Fatal(code)
			}
			start := time.Now()
			r2.notify()
			waitFor(t, func() bool { return countType(r2.apns.all(), apns.TypeBackground) == 1 })
			if d := time.Since(start); d > 200*time.Millisecond {
				t.Fatalf("the silent push came %v after the failed ring", d)
			}
		})
	}
}

// Mail that arrives while a ring is on its way is woken when the ring then fails, at once when
// the wake interval allows it, and is covered by the ring when the ring is accepted.
func TestMailDuringARing(t *testing.T) {
	for _, accept := range []bool{false, true} {
		r := newRig(t, func(cfg *Config) { cfg.WakeInterval = 400 * time.Millisecond; cfg.RingWait = time.Second })
		r.apns.reply = func(n apns.Notification, _ int) apns.Result {
			if n.PushType == apns.TypeAlert {
				time.Sleep(100 * time.Millisecond)
				if !accept {
					return apns.Result{Status: 400, Reason: "BadCollapseId"}
				}
			}
			return apns.Result{Status: 200}
		}
		tr := newTestRing()
		r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
		go func() { time.Sleep(30 * time.Millisecond); r.notify() }()
		code, _, _ := r.ring(tr.call())
		if accept {
			if code != 202 {
				t.Fatal(code)
			}
			// the mail during the ring waits for the interval's end after the ring
			time.Sleep(150 * time.Millisecond)
			if n := countType(r.apns.all(), apns.TypeBackground); n != 0 {
				t.Fatalf("%d silent pushes right after an accepted ring", n)
			}
			waitFor(t, func() bool { return countType(r.apns.all(), apns.TypeBackground) == 1 })
			continue
		}
		if code != 400 {
			t.Fatal(code)
		}
		start := time.Now()
		waitFor(t, func() bool { return countType(r.apns.all(), apns.TypeBackground) == 1 })
		if d := time.Since(start); d > 200*time.Millisecond {
			t.Fatalf("the mail during a failed ring was woken %v after it", d)
		}
	}
}

func countType(ns []apns.Notification, typ string) int {
	n := 0
	for _, x := range ns {
		if x.PushType == typ {
			n++
		}
	}
	return n
}

// A network failure towards APNs is logged without the device token: the HTTP client's error
// names the request URL, whose path is the token. The real APNs client, against a closed port.
func TestRingNetworkFailureLogsNoToken(t *testing.T) {
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	p := filepath.Join(t.TempDir(), "AuthKey_ABCDE12345.p8")
	if err := os.WriteFile(p, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600); err != nil {
		t.Fatal(err)
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	host := "https://" + ln.Addr().String()
	ln.Close()
	cfg := apns.KeyConfig{File: p, KeyID: "ABCDE12345", TeamID: "TEAMID1234"}
	client, err := apns.NewClient(map[string]apns.KeyConfig{"sandbox": cfg}, map[string]string{"sandbox": host}, "")
	if err != nil {
		t.Fatal(err)
	}
	var buf lockedBuf
	r := newRig(t, func(c *Config) { c.RingWait = 2 * time.Second })
	r.srv.APNs = client
	r.srv.Log = newLogger(&buf)
	tr := newTestRing()
	r.registerAs(r.c, map[string]any{"rings": []string{tr.hash}})
	if code, out, _ := r.ring(tr.call()); code != 502 {
		t.Fatalf("%d %v", code, out)
	}
	r.notify()
	waitFor(t, func() bool { return strings.Count(buf.String(), "apns unreachable") >= 2 })
	out := buf.String()
	for _, s := range []string{tokA, "/3/device/", r.c.AID()} {
		if strings.Contains(out, s) {
			t.Fatalf("log names %.12s...:\n%s", s, out)
		}
	}
}
