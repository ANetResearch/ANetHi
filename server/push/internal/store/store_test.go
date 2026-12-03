package store

import (
	"context"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func tok(c byte) string { return strings.Repeat(string(c), 64) }

func open(t *testing.T) (*Store, *time.Time) {
	t.Helper()
	now := time.UnixMilli(1_800_000_000_000)
	s, err := Open(filepath.Join(t.TempDir(), "push.db"), func() time.Time { return now })
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	return s, &now
}

func TestDeviceRoundTripAndMove(t *testing.T) {
	ctx := context.Background()
	s, now := open(t)
	if err := s.PutDevice(ctx, Device{AID: "a1", Token: tok('a'), Env: EnvSandbox, Wake: true, LAStartToken: tok('b')}); err != nil {
		t.Fatal(err)
	}
	devs, _ := s.Devices(ctx, "a1")
	if len(devs) != 1 || devs[0].Token != tok('a') || !devs[0].Wake || devs[0].Alert || devs[0].LAStartToken != tok('b') {
		t.Fatalf("%+v", devs)
	}
	// re-registering the same token updates in place
	*now = now.Add(time.Second)
	_ = s.PutDevice(ctx, Device{AID: "a1", Token: tok('a'), Env: EnvProduction, Alert: true})
	devs, _ = s.Devices(ctx, "a1")
	if len(devs) != 1 || devs[0].Env != EnvProduction || devs[0].Wake || !devs[0].Alert {
		t.Fatalf("%+v", devs)
	}
	// the same token under another AID moves it
	_ = s.PutDevice(ctx, Device{AID: "a2", Token: tok('a'), Env: EnvProduction, Wake: true})
	if devs, _ = s.Devices(ctx, "a1"); len(devs) != 0 {
		t.Fatalf("old owner keeps the token: %+v", devs)
	}
	if ok, _ := s.HasAID(ctx, "a2"); !ok {
		t.Fatal("new owner missing")
	}
	if ok, _ := s.HasAID(ctx, "a1"); ok {
		t.Fatal("old owner still present")
	}
}

func TestDeviceCap(t *testing.T) {
	ctx := context.Background()
	s, now := open(t)
	for i := 0; i < MaxDevicesPerAID+2; i++ {
		*now = now.Add(time.Second)
		if err := s.PutDevice(ctx, Device{AID: "a", Token: tok(byte('a' + i)), Env: EnvSandbox, Wake: true}); err != nil {
			t.Fatal(err)
		}
	}
	devs, _ := s.Devices(ctx, "a")
	if len(devs) != MaxDevicesPerAID {
		t.Fatalf("%d devices", len(devs))
	}
	if devs[0].Token != tok('c') { // a and b, the oldest, are gone
		t.Fatalf("oldest kept: %s", devs[0].Token[:1])
	}
}

func TestDelete(t *testing.T) {
	ctx := context.Background()
	s, now := open(t)
	_ = s.PutDevice(ctx, Device{AID: "a", Token: tok('a'), Env: EnvSandbox, Wake: true})
	_ = s.PutDevice(ctx, Device{AID: "a", Token: tok('b'), Env: EnvSandbox, Wake: true})
	_ = s.PutLiveActivity(ctx, LiveActivity{AID: "a", RunID: "r", Token: tok('c'), Env: EnvSandbox, ExpiresAt: now.Add(time.Hour)})
	if n, _ := s.DeleteDevice(ctx, "a", tok('a')); n != 1 {
		t.Fatalf("removed %d", n)
	}
	if n, _ := s.DeleteDevice(ctx, "a", tok('a')); n != 0 {
		t.Fatalf("removed %d of nothing", n)
	}
	if n, _ := s.DeleteDevice(ctx, "a", ""); n != 1 {
		t.Fatalf("removed %d", n)
	}
	if _, ok, _ := s.LiveActivity(ctx, "a", "r"); ok {
		t.Fatal("the live activity outlived its AID's unregistration")
	}
}

func TestDeleteToken(t *testing.T) {
	ctx := context.Background()
	s, now := open(t)
	_ = s.PutDevice(ctx, Device{AID: "a", Token: tok('a'), Env: EnvSandbox, Wake: true})
	_ = s.PutLiveActivity(ctx, LiveActivity{AID: "a", RunID: "r", Token: tok('a'), Env: EnvSandbox, ExpiresAt: now.Add(time.Hour)})
	if err := s.DeleteToken(ctx, tok('a')); err != nil {
		t.Fatal(err)
	}
	if ok, _ := s.HasAID(ctx, "a"); ok {
		t.Fatal("device kept")
	}
	if _, ok, _ := s.LiveActivity(ctx, "a", "r"); ok {
		t.Fatal("activity kept")
	}
}

func TestLiveActivity(t *testing.T) {
	ctx := context.Background()
	s, now := open(t)
	la := LiveActivity{AID: "a", RunID: "r1", Token: tok('a'), Env: EnvProduction, ExpiresAt: now.Add(time.Hour)}
	if err := s.PutLiveActivity(ctx, la); err != nil {
		t.Fatal(err)
	}
	got, ok, err := s.LiveActivity(ctx, "a", "r1")
	if err != nil || !ok || got.Token != tok('a') || got.Env != EnvProduction {
		t.Fatalf("%+v %v %v", got, ok, err)
	}
	*now = now.Add(2 * time.Hour)
	if _, ok, _ := s.LiveActivity(ctx, "a", "r1"); ok {
		t.Fatal("expired token served")
	}
	// a past expiry deletes
	*now = now.Add(-2 * time.Hour)
	_ = s.PutLiveActivity(ctx, la)
	la.ExpiresAt = now.Add(-time.Second)
	_ = s.PutLiveActivity(ctx, la)
	if _, ok, _ := s.LiveActivity(ctx, "a", "r1"); ok {
		t.Fatal("not deleted")
	}
	for i := 0; i < 40; i++ {
		_ = s.PutLiveActivity(ctx, LiveActivity{AID: "a", RunID: "run" + string(rune('A'+i)), Token: tok('a'), Env: EnvSandbox, ExpiresAt: now.Add(time.Duration(i+1) * time.Minute)})
	}
	_, n, _ := s.Counts(ctx)
	if n != 32 {
		t.Fatalf("%d activities kept, want 32", n)
	}
}

func TestMetaAndReopen(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	path := filepath.Join(dir, "push.db")
	s, err := Open(path, nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := s.Meta(ctx, "k"); ok {
		t.Fatal("unset key present")
	}
	_ = s.SetMeta(ctx, "k", "v")
	_ = s.SetMeta(ctx, "k", "v2")
	s.Close()
	s, err = Open(path, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if v, ok, _ := s.Meta(ctx, "k"); !ok || v != "v2" {
		t.Fatalf("%q %v", v, ok)
	}
}

func TestRefusesOtherVersion(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "push.db")
	s, _ := Open(path, nil)
	if _, err := s.db.Exec(`PRAGMA user_version = 99`); err != nil {
		t.Fatal(err)
	}
	s.Close()
	if _, err := Open(path, nil); err == nil || !strings.Contains(err.Error(), "another version") {
		t.Fatalf("opened a database of another version: %v", err)
	}
}

func TestValidToken(t *testing.T) {
	for tk, want := range map[string]bool{
		tok('a'): true, strings.Repeat("0f", 32): true, strings.Repeat("ab", 100): true,
		"": false, "abc": false, strings.Repeat("A", 64): false, strings.Repeat("g", 64): false,
		strings.Repeat("ab", 128): true, strings.Repeat("ab", 256): true,
		strings.Repeat("a", 63): false, strings.Repeat("a", 514): false, tok('a') + "/..": false,
	} {
		if ValidToken(tk) != want {
			t.Errorf("ValidToken(%.12q...)=%v", tk, !want)
		}
	}
}
