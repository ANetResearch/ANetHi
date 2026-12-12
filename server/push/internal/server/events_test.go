package server

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/events"
)

// hubSend is what anet-hub's sendDatagram does: one datagram to the path, no connection kept.
func hubSend(t *testing.T, path string, msg string) {
	t.Helper()
	c, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: path, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if _, err := c.Write([]byte(msg)); err != nil {
		t.Fatal(err)
	}
}

func startEvents(t *testing.T, r *rig) (string, context.CancelFunc) {
	t.Helper()
	dir := t.TempDir()
	os.Chmod(dir, 0o700) // events.Listen needs a directory only this user may write
	path := filepath.Join(dir, "events.sock")
	l, err := events.Listen(path, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { r.srv.RunEvents(ctx, l); close(done) }()
	t.Cleanup(func() { cancel(); <-done })
	return path, cancel
}

func TestEventSinkWakesARegisteredDevice(t *testing.T) {
	r := newRig(t, nil)
	r.register(nil)
	path, _ := startEvents(t, r)
	hubSend(t, path, `{"aid":"`+r.c.AID()+`"}`)
	n := r.apns.waitFor(t, 1)[0]
	if n.Token != tokA || string(n.Payload) != `{"aps":{"content-available":1}}` {
		t.Fatalf("%+v", n)
	}
	code, out := r.do(httptest.NewRequest(http.MethodGet, "/push/healthz", nil))
	ev, _ := out["events"].(map[string]any)
	if code != 200 || ev == nil || ev["taken"] != float64(1) || ev["refused"] != float64(0) {
		t.Fatalf("healthz %d %v", code, out)
	}
}

func TestEventSinkIgnoresUnregisteredAndMalformed(t *testing.T) {
	r := newRig(t, nil)
	path, _ := startEvents(t, r)
	hubSend(t, path, `{"aid":"`+r.c.AID()+`"}`) // not registered: nothing to wake
	hubSend(t, path, `{"aid":"`+r.c.AID()+`","x":1}`)
	hubSend(t, path, `garbage`)
	waitFor(t, func() bool {
		_, out := r.do(httptest.NewRequest(http.MethodGet, "/push/healthz", nil))
		ev, _ := out["events"].(map[string]any)
		return ev != nil && ev["taken"] == float64(1) && ev["refused"] == float64(2)
	})
	time.Sleep(50 * time.Millisecond)
	if n := len(r.apns.all()); n != 0 {
		t.Fatalf("%d pushes", n)
	}
}

// With the sink running, the watcher reconciles: a row the sink already reported does not wake
// the device a second time (which would be a trailing wake at the end of the interval).
func TestWatcherDoesNotRepeatAWakeTheSinkSent(t *testing.T) {
	r := newRig(t, func(c *Config) { c.WakeInterval = 300 * time.Millisecond; c.WatchInterval = 40 * time.Millisecond })
	r.register(nil)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	src := &fakeSource{}
	r.srv.Source = src
	path, _ := startEvents(t, r)
	go r.srv.RunWatcher(ctx)
	waitFor(t, func() bool { _, ok, _ := r.st.Meta(ctx, metaCursor); return ok })

	// The hub commits a row, then sends its datagram; the watcher sees the same row next step.
	src.add(1, r.c.AID())
	hubSend(t, path, `{"aid":"`+r.c.AID()+`"}`)
	r.apns.waitFor(t, 1)
	waitFor(t, func() bool { v, _, _ := r.st.Meta(ctx, metaCursor); return v == "1" })
	time.Sleep(500 * time.Millisecond) // longer than the wake interval: a trailing wake would show
	if n := len(r.apns.all()); n != 1 {
		t.Fatalf("one row reported by the sink and the watcher produced %d wakes, want 1", n)
	}

	// A row whose datagram was lost (relay restart, full buffer) is still found by the watcher.
	src.add(2, r.c.AID())
	r.apns.waitFor(t, 2)
}
