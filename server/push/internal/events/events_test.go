package events

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

const aid = "bafyreihnnooeomsi5widaw5oc2xiisivmuipzalyxxb7mybqwu4uj7ipay"

func TestParseURL(t *testing.T) {
	ok := map[string]string{
		"unix:///run/anet-hub/events.sock": "/run/anet-hub/events.sock",
		"unix:///tmp/e.sock":               "/tmp/e.sock",
	}
	for in, want := range ok {
		got, err := ParseURL(in)
		if err != nil || got != want {
			t.Errorf("ParseURL(%q) = %q, %v; want %q", in, got, err, want)
		}
	}
	for _, in := range []string{
		"", "/run/x.sock", "unix://host/run/x.sock", "unix:relative.sock", "unix:///run/../x.sock",
		"unix:///run/x.sock?mode=1", "unix:///run/x.sock#f", "unixgram:///run/x.sock", "unix://u@/x",
		"unix:///" + strings.Repeat("a", 107),
	} {
		if _, err := ParseURL(in); err == nil {
			t.Errorf("ParseURL(%q) accepted", in)
		}
	}
}

func TestParseExactForm(t *testing.T) {
	if got, ok := Parse([]byte(`{"aid":"` + aid + `"}`)); !ok || got != aid {
		t.Fatalf("well-formed datagram refused: %q %v", got, ok)
	}
	for _, in := range []string{
		``, `{}`, `{"aid":""}`, `{"aid":"` + aid + `"}` + "\n", ` {"aid":"` + aid + `"}`,
		`{"aid": "` + aid + `"}`, `{"aid":"` + aid + `","x":1}`, `{"x":1,"aid":"` + aid + `"}`,
		`{"aid":"` + strings.ToUpper(aid) + `"}`, `{"aid":"` + aid[:len(aid)-1] + `"}`,
		`{"aid":"bafy"}`, `{"aid":"` + aid + `\""}`, `{"aid":` + aid + `}`,
		`{"aid":"` + aid + `"}{"aid":"` + aid + `"}`, `{"aid":"` + strings.Repeat("a", 600) + `"}`,
	} {
		if got, ok := Parse([]byte(in)); ok {
			t.Errorf("Parse(%q) = %q, accepted", in, got)
		}
	}
}

func send(t *testing.T, path string, msg []byte) {
	t.Helper()
	c, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: path, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if _, err := c.Write(msg); err != nil {
		t.Fatal(err)
	}
}

func TestListenerDeliversAndCounts(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "events.sock")
	l, err := Listen(path, 0o660)
	if err != nil {
		t.Fatal(err)
	}
	fi, err := os.Lstat(path)
	if err != nil || fi.Mode()&os.ModeSocket == 0 || fi.Mode().Perm() != 0o660 {
		t.Fatalf("socket file %v %v", fi, err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	var mu sync.Mutex
	var got []string
	done := make(chan error, 1)
	go func() { done <- l.Run(ctx, func(a string) { mu.Lock(); got = append(got, a); mu.Unlock() }) }()

	send(t, path, []byte(`{"aid":"`+aid+`"}`))
	send(t, path, []byte(`{"aid":"nope"}`))
	send(t, path, []byte(strings.Repeat("x", 2000)))
	send(t, path, []byte(`{"aid":"`+aid+`"}`))
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && (l.Received() < 2 || l.Refused() < 2) {
		time.Sleep(5 * time.Millisecond)
	}
	if l.Received() != 2 || l.Refused() != 2 {
		t.Fatalf("received %d refused %d, want 2 and 2", l.Received(), l.Refused())
	}
	mu.Lock()
	if len(got) != 2 || got[0] != aid || got[1] != aid {
		t.Fatalf("delivered %v", got)
	}
	mu.Unlock()
	cancel()
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(path); !os.IsNotExist(err) {
		t.Fatalf("socket file left behind: %v", err)
	}
}

func TestListenReplacesStaleSocketOnly(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "events.sock")
	l1, err := Listen(path, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	l1.conn.Close() // a crashed run leaves the file
	l2, err := Listen(path, 0o600)
	if err != nil {
		t.Fatalf("stale socket not replaced: %v", err)
	}
	if _, err := Listen(path, 0o600); !errors.Is(err, ErrInUse) {
		t.Fatalf("a live socket was taken over: %v", err)
	}
	l2.Close()

	file := filepath.Join(dir, "regular")
	os.WriteFile(file, []byte("keep"), 0o600)
	if _, err := Listen(file, 0o600); err == nil {
		t.Fatal("a regular file was replaced by the socket")
	}
	if b, _ := os.ReadFile(file); string(b) != "keep" {
		t.Fatal("the regular file changed")
	}
}
