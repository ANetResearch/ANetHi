package server

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
	"github.com/ANetResearch/ANetHi/server/push/internal/store"
)

func (r *rig) notify() { r.srv.Notify(context.Background(), r.c.AID()) }

func TestWakeHasNoContent(t *testing.T) {
	r := newRig(t, nil)
	r.register(nil)
	r.notify()
	n := r.apns.waitFor(t, 1)[0]
	if n.PushType != apns.TypeBackground || n.Priority != 5 || n.Topic != "chat.anet.hi" || n.CollapseID != "anet-wake" ||
		n.Env != "sandbox" || n.Token != tokA {
		t.Fatalf("%+v", n)
	}
	if string(n.Payload) != `{"aps":{"content-available":1}}` {
		t.Fatalf("payload %s", n.Payload)
	}
	if n.Expiration.IsZero() || time.Until(n.Expiration) > time.Hour+time.Minute {
		t.Fatalf("expiration %v", n.Expiration)
	}
	for _, s := range []string{r.c.AID(), tokA} {
		if strings.Contains(string(n.Payload), s) {
			t.Fatal("the payload names the AID or the token")
		}
	}
}

func TestAlertWake(t *testing.T) {
	r := newRig(t, nil)
	r.register(map[string]any{"topics": []string{"alert"}})
	r.notify()
	n := r.apns.waitFor(t, 1)[0]
	if n.PushType != apns.TypeAlert || n.Priority != 10 || n.CollapseID != "anet-new" {
		t.Fatalf("%+v", n)
	}
	var m map[string]map[string]any
	json.Unmarshal(n.Payload, &m)
	if m["aps"]["mutable-content"] != float64(1) {
		t.Fatalf("%s", n.Payload)
	}
	if _, has := m["aps"]["content-available"]; has {
		t.Fatal("an alert wake also carries content-available")
	}
}

func TestWakeAndAlertTogetherSendsOneAlertThatAlsoWakes(t *testing.T) {
	r := newRig(t, nil)
	r.register(map[string]any{"topics": []string{"wake", "alert"}})
	r.notify()
	r.apns.waitFor(t, 1)
	time.Sleep(50 * time.Millisecond)
	got := r.apns.all()
	if len(got) != 1 || got[0].PushType != apns.TypeAlert || got[0].Priority != 10 {
		t.Fatalf("%+v", got)
	}
	var m map[string]map[string]any
	json.Unmarshal(got[0].Payload, &m)
	if m["aps"]["content-available"] != float64(1) || m["aps"]["mutable-content"] != float64(1) {
		t.Fatalf("an alert for a wake+alert device must also carry content-available: %s", got[0].Payload)
	}
	for _, s := range []string{r.c.AID(), tokA} {
		if strings.Contains(string(got[0].Payload), s) {
			t.Fatal("the payload names the AID or the token")
		}
	}
}

func TestBurstIsCoalescedToAFirstAndATrailingWake(t *testing.T) {
	r := newRig(t, nil) // interval 150 ms
	r.register(nil)
	for i := 0; i < 20; i++ {
		r.notify()
		time.Sleep(2 * time.Millisecond)
	}
	r.apns.waitFor(t, 2)
	time.Sleep(400 * time.Millisecond)
	if n := len(r.apns.all()); n != 2 {
		t.Fatalf("a burst of 20 produced %d pushes, want 2 (first and trailing)", n)
	}
	// quiet for longer than the interval, then one more: sent at once
	time.Sleep(200 * time.Millisecond)
	r.notify()
	r.apns.waitFor(t, 3)
}

func TestNoWakeBeforeRegistration(t *testing.T) {
	r := newRig(t, nil)
	r.notify()
	time.Sleep(50 * time.Millisecond)
	if n := len(r.apns.all()); n != 0 {
		t.Fatalf("%d pushes to an unregistered AID", n)
	}
}

func TestEachDeviceIsRateLimitedOnItsOwn(t *testing.T) {
	r := newRig(t, nil)
	r.register(nil)
	r.register(map[string]any{"apns_token": tokB})
	r.notify()
	got := r.apns.waitFor(t, 2)
	if got[0].Token == got[1].Token {
		t.Fatal("one device twice")
	}
}

func TestDeadTokenIsDeleted(t *testing.T) {
	r := newRig(t, nil)
	r.apns.reply = func(apns.Notification, int) apns.Result {
		return apns.Result{Status: 410, Reason: "Unregistered", Timestamp: 1}
	}
	r.register(nil)
	r.register(map[string]any{"apns_token": tokB})
	r.notify()
	r.apns.waitFor(t, 2)
	waitFor(t, func() bool { ok, _ := r.st.HasAID(context.Background(), r.c.AID()); return !ok })
	if r.srv.health.dead.Load() != 2 {
		t.Fatalf("dead=%d", r.srv.health.dead.Load())
	}
}

func TestBadDeviceTokenIsDeleted(t *testing.T) {
	r := newRig(t, nil)
	r.apns.reply = func(apns.Notification, int) apns.Result {
		return apns.Result{Status: 400, Reason: "BadDeviceToken"}
	}
	r.register(nil)
	r.notify()
	waitFor(t, func() bool { ok, _ := r.st.HasAID(context.Background(), r.c.AID()); return !ok })
}

func TestRetriesTransientFailures(t *testing.T) {
	for name, fail := range map[string]apns.Result{
		"429":     {Status: 429, Reason: "TooManyRequests"},
		"503":     {Status: 503, Reason: "ServiceUnavailable"},
		"network": {Err: errors.New("connection reset")},
	} {
		t.Run(name, func(t *testing.T) {
			r := newRig(t, nil)
			r.apns.reply = func(_ apns.Notification, n int) apns.Result {
				if n < 3 {
					return fail
				}
				return apns.Result{Status: 200}
			}
			r.register(nil)
			r.notify()
			r.apns.waitFor(t, 3)
			waitFor(t, func() bool { return r.srv.health.sent.Load() == 1 })
			if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); !ok {
				t.Fatal("a transient failure removed the device")
			}
		})
	}
}

func TestGivesUpAfterThreeTries(t *testing.T) {
	r := newRig(t, nil)
	r.apns.reply = func(apns.Notification, int) apns.Result {
		return apns.Result{Status: 500, Reason: "InternalServerError"}
	}
	r.register(nil)
	r.notify()
	r.apns.waitFor(t, 3)
	waitFor(t, func() bool { return r.srv.health.dropped.Load() == 1 })
	time.Sleep(50 * time.Millisecond)
	if n := len(r.apns.all()); n != 3 {
		t.Fatalf("%d attempts", n)
	}
	if ok, _ := r.st.HasAID(context.Background(), r.c.AID()); !ok {
		t.Fatal("device removed for a server error")
	}
}

func TestPermanentErrorIsNotRetried(t *testing.T) {
	r := newRig(t, nil)
	r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: 400, Reason: "BadTopic"} }
	r.register(nil)
	r.notify()
	r.apns.waitFor(t, 1)
	waitFor(t, func() bool { return r.srv.health.dropped.Load() == 1 })
	time.Sleep(50 * time.Millisecond)
	if n := len(r.apns.all()); n != 1 {
		t.Fatalf("%d attempts for a request APNs called bad", n)
	}
}

func TestLogsCarryNoTokensOrAIDs(t *testing.T) {
	var buf lockedBuf
	r := newRig(t, nil)
	r.srv.Log = newLogger(&buf)
	r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: 410, Reason: "Unregistered"} }
	r.register(nil)
	r.notify()
	waitFor(t, func() bool { ok, _ := r.st.HasAID(context.Background(), r.c.AID()); return !ok })
	out := buf.String()
	if out == "" {
		t.Fatal("nothing logged")
	}
	for _, s := range []string{r.c.AID(), tokA} {
		if strings.Contains(out, s) {
			t.Fatalf("log names %.8s...:\n%s", s, out)
		}
	}
	if !strings.Contains(out, Hash(tokA)) {
		t.Fatalf("log has no hashed prefix:\n%s", out)
	}
}

// ---- watcher ----

func TestWatcherWakesRegisteredAIDsOnly(t *testing.T) {
	r := newRig(t, nil)
	src := &fakeSource{}
	src.set(func(f *fakeSource) { f.max = 10 }) // mail already waiting when the relay starts
	src.add(10, r.c.AID())
	r.srv.Source = src
	r.register(nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go r.srv.RunWatcher(ctx)
	waitFor(t, func() bool { v, ok, _ := r.st.Meta(ctx, metaCursor); return ok && v == "10" })
	if len(r.apns.all()) != 0 {
		t.Fatal("woke for mail that was there before the relay started")
	}
	src.add(11, "bsomeoneelse")
	src.add(12, r.c.AID())
	src.add(13, r.c.AID())
	r.apns.waitFor(t, 1)
	waitFor(t, func() bool { v, _, _ := r.st.Meta(ctx, metaCursor); return v == "13" })
	time.Sleep(50 * time.Millisecond)
	if got := r.apns.all(); len(got) != 1 || got[0].Token != tokA {
		t.Fatalf("%+v", got)
	}
}

func TestWatcherResumesFromTheSavedCursor(t *testing.T) {
	r := newRig(t, nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	r.st.SetMeta(ctx, metaCursor, "5")
	src := &fakeSource{}
	src.add(5, r.c.AID()) // already seen before the restart
	src.add(6, r.c.AID()) // arrived while the relay was down
	r.srv.Source = src
	r.register(nil)
	go r.srv.RunWatcher(ctx)
	r.apns.waitFor(t, 1)
	waitFor(t, func() bool { v, _, _ := r.st.Meta(ctx, metaCursor); return v == "6" })
	time.Sleep(50 * time.Millisecond)
	if n := len(r.apns.all()); n != 1 {
		t.Fatalf("%d pushes", n)
	}
}

func TestWatcherFollowsARestoredHub(t *testing.T) {
	r := newRig(t, nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	r.st.SetMeta(ctx, metaCursor, "500")
	src := &fakeSource{}
	src.set(func(f *fakeSource) { f.max = 20 }) // the hub came back from an older backup
	r.srv.Source = src
	r.register(nil)
	go r.srv.RunWatcher(ctx)
	waitFor(t, func() bool { v, _, _ := r.st.Meta(ctx, metaCursor); return v == "20" })
	src.add(21, r.c.AID())
	r.apns.waitFor(t, 1)
}

func TestWatcherSkipsRowsAckedBeforeItLooked(t *testing.T) {
	r := newRig(t, nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	src := &fakeSource{}
	r.srv.Source = src
	r.register(nil)
	go r.srv.RunWatcher(ctx)
	waitFor(t, func() bool { _, ok, _ := r.st.Meta(ctx, metaCursor); return ok })
	src.set(func(f *fakeSource) { f.max = 30 }) // ids issued, rows already acked: Since returns nothing
	waitFor(t, func() bool { v, _, _ := r.st.Meta(ctx, metaCursor); return v == "30" })
	if len(r.apns.all()) != 0 {
		t.Fatal("woke for nothing")
	}
}

func TestWatcherRefusesAnUnknownSchemaAndRecovers(t *testing.T) {
	r := newRig(t, nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	src := &fakeSource{checkErr: errors.Join(hubdb.ErrSchema, errors.New("user_version 4"))}
	src.add(1, r.c.AID())
	r.srv.Source = src
	r.register(nil)
	go r.srv.RunWatcher(ctx)
	waitFor(t, func() bool { return healthState(r.srv) == "schema-refused" })
	if code, out := r.do(httptest.NewRequest(http.MethodGet, "/push/healthz", nil)); code != 503 || out["watcher"] != "schema-refused" {
		t.Fatalf("%d %v", code, out)
	}
	if _, ok, _ := r.st.Meta(ctx, metaCursor); ok {
		t.Fatal("read the mailbox on a schema it refuses")
	}
	// the refusal is re-evaluated each tick while refused: a hub downgraded back is followed again
	src.set(func(f *fakeSource) { f.checkErr = nil })
	waitFor(t, func() bool { return healthState(r.srv) == "ok" })
}

func TestWatcherReportsReadErrors(t *testing.T) {
	r := newRig(t, nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	src := &fakeSource{maxErr: errors.New("database is locked")}
	r.srv.Source = src
	go r.srv.RunWatcher(ctx)
	waitFor(t, func() bool { return healthState(r.srv) == "error" })
	src.set(func(f *fakeSource) { f.maxErr = nil })
	waitFor(t, func() bool { return healthState(r.srv) == "ok" })
}

func TestCheckSource(t *testing.T) {
	r := newRig(t, nil)
	if err := r.srv.CheckSource(context.Background()); err != nil {
		t.Fatal(err)
	}
	r.srv.Source = &fakeSource{checkErr: hubdb.ErrSchema}
	if err := r.srv.CheckSource(context.Background()); !errors.Is(err, hubdb.ErrSchema) {
		t.Fatal(err)
	}
}

// ---- internal live activity sender ----

func (r *rig) admin(body any) (int, map[string]any) {
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, "/internal/v1/live-activity", strings.NewReader(string(raw)))
	w := httptest.NewRecorder()
	r.srv.AdminHandler().ServeHTTP(w, req)
	var out map[string]any
	json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func TestLiveActivityUpdateAndEnd(t *testing.T) {
	r := newRig(t, nil)
	r.register(map[string]any{"env": "production"})
	r.callAs(r.c, "push-live-activity", "/push/v1/live-activity", map[string]any{"aid": r.c.AID(), "run_id": "run1", "update_token": tokC, "ttl": 3600})
	code, out := r.admin(map[string]any{"aid": r.c.AID(), "run_id": "run1", "event": "update",
		"content_state": map[string]any{"phase": "waiting_for_phone"}, "stale_in_s": 600})
	if code != 200 {
		t.Fatalf("%d %v", code, out)
	}
	n := r.apns.all()[0]
	if n.PushType != apns.TypeLiveActivity || n.Topic != "chat.anet.hi.push-type.liveactivity" || n.Priority != 5 ||
		n.Token != tokC || n.Env != "production" {
		t.Fatalf("%+v", n)
	}
	var m map[string]map[string]any
	json.Unmarshal(n.Payload, &m)
	if m["aps"]["event"] != "update" || m["aps"]["content-state"].(map[string]any)["phase"] != "waiting_for_phone" {
		t.Fatalf("%s", n.Payload)
	}
	// end, urgent
	code, _ = r.admin(map[string]any{"aid": r.c.AID(), "run_id": "run1", "event": "end", "priority": 10,
		"content_state": map[string]any{"phase": "done"}, "dismiss_in_s": 60})
	if code != 200 {
		t.Fatal(code)
	}
	if got := r.apns.all()[1]; got.Priority != 10 {
		t.Fatalf("%+v", got)
	}
	// the token is spent once the activity ended
	if code, out := r.admin(map[string]any{"aid": r.c.AID(), "run_id": "run1", "event": "update", "content_state": map[string]any{}}); code != 404 || out["reason"] != "no_target" {
		t.Fatalf("%d %v", code, out)
	}
}

func TestLiveActivityDeadTokenIsForgotten(t *testing.T) {
	r := newRig(t, nil)
	r.register(nil)
	r.callAs(r.c, "push-live-activity", "/push/v1/live-activity", map[string]any{"aid": r.c.AID(), "run_id": "run1", "update_token": tokC, "ttl": 3600})
	r.apns.reply = func(apns.Notification, int) apns.Result { return apns.Result{Status: 410, Reason: "Unregistered"} }
	code, _ := r.admin(map[string]any{"aid": r.c.AID(), "run_id": "run1", "event": "update", "content_state": map[string]any{"a": 1}})
	if code != 502 {
		t.Fatalf("%d", code)
	}
	if _, ok, _ := r.st.LiveActivity(context.Background(), r.c.AID(), "run1"); ok {
		t.Fatal("dead activity token kept")
	}
}

func TestLiveActivityStart(t *testing.T) {
	r := newRig(t, nil)
	r.register(map[string]any{"la_start_token": tokB})
	r.register(map[string]any{"apns_token": tokC}) // a second device without a start token
	code, out := r.admin(map[string]any{"aid": r.c.AID(), "event": "start", "content_state": map[string]any{"phase": "resume"},
		"attributes_type": "AgentActivityAttributes", "attributes": map[string]any{"mode": "run"},
		"alert_title": "Run paused", "alert_body": "Open ANet Hi to continue", "input_push_token": true, "priority": 10})
	if code != 200 {
		t.Fatalf("%d %v", code, out)
	}
	got := r.apns.all()
	if len(got) != 1 || got[0].Token != tokB || got[0].Priority != 10 {
		t.Fatalf("%+v", got)
	}
	if !strings.Contains(string(got[0].Payload), `"event":"start"`) {
		t.Fatalf("%s", got[0].Payload)
	}
	// nobody with a start token
	r2 := newRig(t, nil)
	r2.register(nil)
	if code, out := r2.admin(map[string]any{"aid": r2.c.AID(), "event": "start", "content_state": map[string]any{},
		"attributes_type": "A", "attributes": map[string]any{}, "alert_title": "x"}); code != 404 {
		t.Fatalf("%d %v", code, out)
	}
}

func TestAdminValidation(t *testing.T) {
	r := newRig(t, nil)
	for name, body := range map[string]any{
		"no aid":         map[string]any{"event": "update", "run_id": "r", "content_state": map[string]any{}},
		"no run":         map[string]any{"aid": "a", "event": "update", "content_state": map[string]any{}},
		"bad event":      map[string]any{"aid": "a", "run_id": "r", "event": "pause", "content_state": map[string]any{}},
		"bad priority":   map[string]any{"aid": "a", "run_id": "r", "event": "update", "content_state": map[string]any{}, "priority": 7},
		"unknown field":  map[string]any{"aid": "a", "run_id": "r", "event": "update", "content_state": map[string]any{}, "x": 1},
		"no state":       map[string]any{"aid": "a", "run_id": "r", "event": "update"},
		"start no alert": map[string]any{"aid": "a", "event": "start", "content_state": map[string]any{}, "attributes_type": "A", "attributes": map[string]any{}},
	} {
		code, _ := r.admin(body)
		if code < 400 || code >= 500 && code != 400 && code != 502 {
			t.Errorf("%s: %d", name, code)
		}
		if code == 200 {
			t.Errorf("%s accepted", name)
		}
	}
	if n := len(r.apns.all()); n != 0 {
		t.Fatalf("%d pushes from invalid requests", n)
	}
}

var _ = store.EnvSandbox
