package server

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/identity/identitytest"
	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/auth"
	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
	"github.com/ANetResearch/ANetHi/server/push/internal/store"
)

const svc = "hub.example/push"

var tokA = strings.Repeat("ab", 32)
var tokB = strings.Repeat("cd", 32)
var tokC = strings.Repeat("ef", 32)

// fakeAPNs records sends and answers from a script.
type fakeAPNs struct {
	mu    sync.Mutex
	sent  []apns.Notification
	reply func(n apns.Notification, count int) apns.Result
}

func (f *fakeAPNs) Send(_ context.Context, n apns.Notification) apns.Result {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.sent = append(f.sent, n)
	if f.reply != nil {
		return f.reply(n, len(f.sent))
	}
	return apns.Result{Status: 200}
}

func (f *fakeAPNs) all() []apns.Notification {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]apns.Notification(nil), f.sent...)
}

func (f *fakeAPNs) waitFor(t *testing.T, n int) []apns.Notification {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if got := f.all(); len(got) >= n {
			return got
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("waited for %d pushes, got %d", n, len(f.all()))
	return nil
}

type kels struct {
	mu   sync.Mutex
	kels map[string][]byte
}

func (k *kels) KEL(_ context.Context, aid string) ([]byte, bool, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	b, ok := k.kels[aid]
	return b, ok, nil
}

type rig struct {
	t    *testing.T
	srv  *Server
	apns *fakeAPNs
	st   *store.Store
	rs   *store.Rings
	c    *identity.Controller
	ts   uint64
	h    http.Handler
}

func newRig(t *testing.T, mod func(*Config)) *rig {
	t.Helper()
	st, err := store.Open(filepath.Join(t.TempDir(), "push.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	rs, err := store.OpenRings(filepath.Join(t.TempDir(), "ring.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { rs.Close() })
	c, err := identitytest.Agent()
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := identity.MarshalKEL(c.KEL())
	cfg := Config{Service: svc, Topic: "chat.anet.hi", WakeInterval: 150 * time.Millisecond, AlertInterval: 150 * time.Millisecond,
		WatchInterval: 10 * time.Millisecond, RetryBase: 5 * time.Millisecond}
	if mod != nil {
		mod(&cfg)
	}
	f := &fakeAPNs{}
	v := &auth.Verifier{Service: svc, KELs: &kels{kels: map[string][]byte{c.AID(): raw}}}
	s := New(cfg, st, rs, v, f, nil, log.New(io.Discard, "", 0))
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	s.SetContext(ctx)
	r := &rig{t: t, srv: s, apns: f, st: st, rs: rs, c: c, h: s.Handler()}
	time.Sleep(2 * time.Millisecond)
	r.ts = uint64(time.Now().UnixMilli()) + 1
	return r
}

// call sends a signed request through the real handler chain.
func (r *rig) call(path string, body any) (int, map[string]any) {
	r.t.Helper()
	return r.callAs(r.c, auth.ActionRegister, path, body)
}

func (r *rig) callAs(c *identity.Controller, action, path string, body any) (int, map[string]any) {
	r.t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	r.ts++
	auth.SignRequest(req, c, action, svc, r.ts, raw)
	return r.do(req)
}

func (r *rig) do(req *http.Request) (int, map[string]any) {
	r.t.Helper()
	w := httptest.NewRecorder()
	r.h.ServeHTTP(w, req)
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func (r *rig) register(extra map[string]any) {
	r.t.Helper()
	body := map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox", "topics": []string{"wake"}}
	for k, v := range extra {
		body[k] = v
	}
	if code, out := r.call("/push/v1/register", body); code != 200 {
		r.t.Fatalf("register: %d %v", code, out)
	}
}

func TestRegisterStoresAndReplaces(t *testing.T) {
	r := newRig(t, nil)
	r.register(map[string]any{"la_start_token": tokB, "topics": []string{"wake", "alert"}})
	devs, _ := r.st.Devices(context.Background(), r.c.AID())
	if len(devs) != 1 || devs[0].Token != tokA || devs[0].Env != "sandbox" || !devs[0].Wake || !devs[0].Alert || devs[0].LAStartToken != tokB {
		t.Fatalf("%+v", devs)
	}
	r.register(map[string]any{"env": "production"})
	devs, _ = r.st.Devices(context.Background(), r.c.AID())
	if len(devs) != 1 || devs[0].Env != "production" || devs[0].Alert || devs[0].LAStartToken != "" {
		t.Fatalf("second registration did not replace: %+v", devs)
	}
}

func TestRegisterDefaultsToWake(t *testing.T) {
	r := newRig(t, nil)
	if code, _ := r.call("/push/v1/register", map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "production"}); code != 200 {
		t.Fatal(code)
	}
	devs, _ := r.st.Devices(context.Background(), r.c.AID())
	if !devs[0].Wake || devs[0].Alert {
		t.Fatalf("%+v", devs)
	}
}

func TestRegisterValidation(t *testing.T) {
	r := newRig(t, nil)
	other, _ := identity.InceptAgent(9)
	for name, tc := range map[string]struct {
		body   any
		reason string
	}{
		"aid is someone else's": {map[string]any{"aid": other.AID(), "apns_token": tokA, "env": "sandbox"}, "aid_mismatch"},
		"short token":           {map[string]any{"aid": r.c.AID(), "apns_token": "abcd", "env": "sandbox"}, "bad_token"},
		"upper case token":      {map[string]any{"aid": r.c.AID(), "apns_token": strings.ToUpper(tokA), "env": "sandbox"}, "bad_token"},
		"bad env":               {map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "staging"}, "bad_env"},
		"bad topic":             {map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox", "topics": []string{"voip"}}, "bad_topic"},
		"bad la token":          {map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox", "la_start_token": "zz"}, "bad_token"},
		"unknown field":         {map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox", "alert_text": "x"}, "bad_body"},
	} {
		code, out := r.call("/push/v1/register", tc.body)
		if code != 400 || out["reason"] != tc.reason {
			t.Errorf("%s: %d %v", name, code, out)
		}
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); ok {
		t.Fatal("a refused registration left a device")
	}
}

func TestEndpointsRequireSignature(t *testing.T) {
	r := newRig(t, nil)
	for _, p := range []string{"/push/v1/register", "/push/v1/unregister", "/push/v1/live-activity"} {
		req := httptest.NewRequest(http.MethodPost, p, strings.NewReader(`{}`))
		if code, out := r.do(req); code != 401 || out["reason"] != "auth_headers" {
			t.Errorf("%s unsigned: %d %v", p, code, out)
		}
	}
	// a signature made for one endpoint's action does not open another's
	body := map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox"}
	if code, out := r.callAs(r.c, auth.ActionUnregister, "/push/v1/register", body); code != 401 || out["reason"] != "bad_signature" {
		t.Errorf("wrong action: %d %v", code, out)
	}
}

func TestStrangerCannotRegister(t *testing.T) {
	r := newRig(t, nil)
	stranger, _ := identity.InceptAgent(5)
	code, out := r.callAs(stranger, auth.ActionRegister, "/push/v1/register",
		map[string]any{"aid": stranger.AID(), "apns_token": tokA, "env": "sandbox"})
	if code != 401 || out["reason"] != "unknown_aid" {
		t.Fatalf("%d %v", code, out)
	}
	// and cannot point someone else's AID at its own phone
	code, _ = r.callAs(stranger, auth.ActionRegister, "/push/v1/register",
		map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox"})
	if code != 401 && code != 400 {
		t.Fatalf("%d", code)
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); ok {
		t.Fatal("registered a device for an AID the caller does not hold")
	}
}

func TestReplayedRegistrationIsRefused(t *testing.T) {
	r := newRig(t, nil)
	raw, _ := json.Marshal(map[string]any{"aid": r.c.AID(), "apns_token": tokA, "env": "sandbox"})
	mk := func() *http.Request {
		req := httptest.NewRequest(http.MethodPost, "/push/v1/register", bytes.NewReader(raw))
		auth.SignRequest(req, r.c, auth.ActionRegister, svc, r.ts+100, raw)
		return req
	}
	if code, _ := r.do(mk()); code != 200 {
		t.Fatal(code)
	}
	if code, out := r.do(mk()); code != 401 || out["reason"] != "replayed" {
		t.Fatalf("%d %v", code, out)
	}
}

func TestUnregister(t *testing.T) {
	r := newRig(t, nil)
	r.register(nil)
	r.register(map[string]any{"apns_token": tokB})
	ua := func(body map[string]any) (int, map[string]any) {
		body["aid"] = r.c.AID()
		return r.callAs(r.c, auth.ActionUnregister, "/push/v1/unregister", body)
	}
	if code, out := ua(map[string]any{"apns_token": tokA}); code != 200 || out["removed"] != float64(1) {
		t.Fatalf("%d %v", code, out)
	}
	devs, _ := r.st.Devices(context.Background(), r.c.AID())
	if len(devs) != 1 || devs[0].Token != tokB {
		t.Fatalf("%+v", devs)
	}
	if code, out := ua(map[string]any{}); code != 200 || out["removed"] != float64(1) {
		t.Fatalf("%d %v", code, out)
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); ok {
		t.Fatal("still registered")
	}
	if code, out := ua(map[string]any{"apns_token": "x"}); code != 400 || out["reason"] != "bad_token" {
		t.Fatalf("%d %v", code, out)
	}
	if code, out := r.callAs(r.c, auth.ActionUnregister, "/push/v1/unregister", map[string]any{"aid": "other"}); code != 400 || out["reason"] != "aid_mismatch" {
		t.Fatalf("%d %v", code, out)
	}
}

func TestUnregisterStopsPendingWake(t *testing.T) {
	r := newRig(t, nil)
	r.register(nil)
	r.srv.Notify(context.Background(), r.c.AID()) // sent now
	r.srv.Notify(context.Background(), r.c.AID()) // a trailing one is armed
	r.apns.waitFor(t, 1)
	r.callAs(r.c, auth.ActionUnregister, "/push/v1/unregister", map[string]any{"aid": r.c.AID()})
	time.Sleep(300 * time.Millisecond)
	if n := len(r.apns.all()); n != 1 {
		t.Fatalf("%d pushes after unregistering", n)
	}
}

func TestLiveActivityRegistration(t *testing.T) {
	r := newRig(t, nil)
	la := func(body map[string]any) (int, map[string]any) {
		body["aid"] = r.c.AID()
		return r.callAs(r.c, auth.ActionLiveActivity, "/push/v1/live-activity", body)
	}
	if code, out := la(map[string]any{"run_id": "r1", "update_token": tokC, "ttl": 3600}); code != 409 || out["reason"] != "no_device" {
		t.Fatalf("without a device and env: %d %v", code, out)
	}
	r.register(map[string]any{"env": "production"})
	if code, out := la(map[string]any{"run_id": "r1", "update_token": tokC, "ttl": 3600}); code != 200 {
		t.Fatalf("%d %v", code, out)
	}
	got, ok, _ := r.st.LiveActivity(context.Background(), r.c.AID(), "r1")
	if !ok || got.Token != tokC || got.Env != "production" {
		t.Fatalf("%+v %v", got, ok)
	}
	// a ttl beyond Apple's twelve hours is cut
	la(map[string]any{"run_id": "r2", "update_token": tokC, "ttl": 99999999, "env": "sandbox"})
	got, _, _ = r.st.LiveActivity(context.Background(), r.c.AID(), "r2")
	if d := time.Until(got.ExpiresAt); d > MaxLiveActivityTTL+time.Minute || d < MaxLiveActivityTTL-time.Minute {
		t.Fatalf("expires in %v", d)
	}
	for name, body := range map[string]map[string]any{
		"bad run id": {"run_id": "a/b", "update_token": tokC, "ttl": 5},
		"bad token":  {"run_id": "r3", "update_token": "x", "ttl": 5},
		"bad ttl":    {"run_id": "r3", "update_token": tokC, "ttl": -1},
		"bad env":    {"run_id": "r3", "update_token": tokC, "ttl": 5, "env": "x"},
	} {
		if code, _ := la(body); code != 400 {
			t.Errorf("%s: %d", name, code)
		}
	}
	// ttl 0 deletes
	if code, _ := la(map[string]any{"run_id": "r1", "ttl": 0}); code != 200 {
		t.Fatal(code)
	}
	if _, ok, _ := r.st.LiveActivity(context.Background(), r.c.AID(), "r1"); ok {
		t.Fatal("not deleted")
	}
}

// adminHealth reads GET /internal/v1/health from the admin handler.
func (r *rig) adminHealth() (int, map[string]any) {
	r.t.Helper()
	w := httptest.NewRecorder()
	r.srv.AdminHandler().ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/internal/v1/health", nil))
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

// publicHealth reads GET /push/healthz and checks that it says nothing but ok.
func (r *rig) publicHealth() int {
	r.t.Helper()
	w := httptest.NewRecorder()
	r.h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/push/healthz", nil))
	var out map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil || len(out) != 1 || out["ok"] != (w.Code == 200) {
		r.t.Fatalf("public health %d %s: want only {\"ok\":bool}", w.Code, w.Body.String())
	}
	return w.Code
}

func TestHealthz(t *testing.T) {
	r := newRig(t, func(c *Config) { c.Version = "0.3.0" })
	if code := r.publicHealth(); code != 200 {
		t.Fatalf("public %d", code)
	}
	code, out := r.adminHealth()
	if code != 200 || out["ok"] != true || out["service"] != "anet-push" || out["version"] != "0.3.0" {
		t.Fatalf("%d %v", code, out)
	}
	if f, _ := out["features"].([]any); len(f) != 1 || f[0] != "ring" {
		t.Fatalf("features %v", out["features"])
	}
	for _, k := range []string{"sent", "dead", "dropped", "rings_accepted", "rings_unknown", "rings_limited", "rings_refused", "rings_failed"} {
		if _, has := out[k]; !has {
			t.Errorf("admin health lacks %s: %v", k, out)
		}
	}
	if _, has := out["devices"]; has {
		t.Error("health discloses counts of registered devices")
	}
	// with a watcher configured and not running, it is unhealthy
	r.srv.Source = &fakeSource{}
	if code := r.publicHealth(); code != 503 {
		t.Fatalf("watcher not running: %d", code)
	}
	if code, _ := r.adminHealth(); code != 503 {
		t.Fatalf("admin, watcher not running: %d", code)
	}
	// a rejected provider token is unhealthy; a dead device token is not
	r.srv.Source = nil
	r.srv.health.apnsResult(apns.Result{Status: 403, Reason: "InvalidProviderToken"}, time.Now())
	if code := r.publicHealth(); code != 503 {
		t.Fatalf("public %d", code)
	}
	if code, out := r.adminHealth(); code != 503 || out["apns_last_error"] != "InvalidProviderToken" {
		t.Fatalf("%d %v", code, out)
	}
	r.srv.health.apnsResult(apns.Result{Status: 200}, time.Now().Add(time.Second))
	if code := r.publicHealth(); code != 200 {
		t.Fatalf("recovered: %d", code)
	}
}

func TestRateLimit(t *testing.T) {
	r := newRig(t, func(c *Config) { c.RequestRate, c.RequestBurst = 1, 3 })
	codes := map[int]int{}
	for i := 0; i < 8; i++ {
		req := httptest.NewRequest(http.MethodPost, "/push/v1/register", strings.NewReader(`{}`))
		c, _ := r.do(req)
		codes[c]++
	}
	if codes[429] < 4 || codes[401] != 3 {
		t.Fatalf("%v", codes)
	}
}

func TestLimiter(t *testing.T) {
	l := newLimiter(10, 2)
	now := time.Unix(100, 0)
	if !l.allow(now) || !l.allow(now) || l.allow(now) {
		t.Fatal("burst")
	}
	if !l.allow(now.Add(150 * time.Millisecond)) {
		t.Fatal("refill")
	}
}

func TestHash(t *testing.T) {
	if h := Hash("baid"); len(h) != 8 || strings.Contains(h, "baid") || h != Hash("baid") {
		t.Fatal(h)
	}
}

type fakeSource struct {
	mu       sync.Mutex
	max      int64
	evs      []hubdb.Event
	checkErr error
	maxErr   error
}

func (f *fakeSource) Check(context.Context) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.checkErr
}
func (f *fakeSource) MaxID(context.Context) (int64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.max, f.maxErr
}
func (f *fakeSource) Since(_ context.Context, after int64, limit int) ([]hubdb.Event, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	var out []hubdb.Event
	for _, e := range f.evs {
		if e.ID > after && len(out) < limit {
			out = append(out, e)
		}
	}
	return out, nil
}
func (f *fakeSource) add(id int64, aid string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.evs = append(f.evs, hubdb.Event{ID: id, AID: aid})
	f.max = max(f.max, id)
}
func (f *fakeSource) set(fn func(*fakeSource)) { f.mu.Lock(); defer f.mu.Unlock(); fn(f) }
