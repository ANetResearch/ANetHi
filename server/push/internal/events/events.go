// Package events receives the mailbox event sink of anet-hub 0.4.0 (connectivity v2 section
// 3.1.9; docs/design/harness/18-push-and-continuation.md section 5.2).
//
// With anet-hub --mailbox-events unix:///<path>, the hub sends one SOCK_DGRAM datagram to the
// socket at <path> after every committed enqueue, holding exactly the bytes {"aid":"<AID>"}: no
// other member, no whitespace, no newline. The hub never waits: a datagram nobody receives is
// dropped on the hub side. This package owns the listening socket (anet-push binds it, so its
// mode and group are anet-push's to set) and turns each well-formed datagram into an AID.
//
// What a datagram may carry is fixed: anything that is not exactly that form, or names a value
// that is not an AID, is dropped and counted, never logged. A local process that can write to
// the socket can at most cause wakes for AIDs that registered a device (the dispatcher coalesces
// them per device interval); it learns nothing.
package events

import (
	"bytes"
	"context"
	"errors"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"syscall"

	"github.com/ANetResearch/ANetCore/identity"
)

// MaxDatagram bounds what is read per datagram: the longest well-formed one is a few dozen bytes
// longer than an AID. A longer datagram is truncated by the kernel and refused here.
const MaxDatagram = 512

var (
	prefix = []byte(`{"aid":"`)
	suffix = []byte(`"}`)
)

// ParseURL reads the flag value: unix:// followed by an absolute, clean socket path of at most
// 107 bytes (sun_path on Linux), the same rule as anet-hub's ParseEventSinkURL, so one value can
// be given to both processes.
func ParseURL(raw string) (string, error) {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "unix" || u.Host != "" || u.User != nil || u.RawQuery != "" ||
		u.Fragment != "" || u.Opaque != "" {
		return "", errors.New("the mailbox event socket is unix:// followed by an absolute path, such as unix:///run/anet-hub/events.sock")
	}
	p := u.Path
	if !filepath.IsAbs(p) || filepath.Clean(p) != p || strings.ContainsRune(p, 0) {
		return "", errors.New("the mailbox event socket path must be absolute and clean")
	}
	if len(p) > 107 {
		return "", errors.New("the mailbox event socket path is longer than a Unix socket path may be (107 bytes)")
	}
	return p, nil
}

// Parse returns the AID of one datagram, or false when the datagram is not exactly
// {"aid":"<AID>"} with an AID that identity.ValidAID accepts.
func Parse(b []byte) (string, bool) {
	if len(b) > MaxDatagram || !bytes.HasPrefix(b, prefix) || !bytes.HasSuffix(b, suffix) ||
		len(b) < len(prefix)+len(suffix) {
		return "", false
	}
	aid := string(b[len(prefix) : len(b)-len(suffix)])
	// ValidAID admits only "b" and lower-case base32, so a quote, a backslash or an escape
	// cannot hide inside the value and the exact-bytes test above is the whole JSON check.
	if !identity.ValidAID(aid) {
		return "", false
	}
	return aid, true
}

// Listener is the bound datagram socket and its counters.
type Listener struct {
	conn     *net.UnixConn
	path     string
	received atomic.Int64
	refused  atomic.Int64
}

// ErrInUse: another process listens on the socket path.
var ErrInUse = errors.New("another process listens on the mailbox event socket")

// Listen binds a Unix datagram socket at path with file mode mode. A stale socket left by an
// earlier run is removed; a socket another process still listens on is ErrInUse, and any other
// file at path is an error (it is never overwritten).
func Listen(path string, mode os.FileMode) (*Listener, error) {
	if fi, err := os.Lstat(path); err == nil {
		if fi.Mode()&os.ModeSocket == 0 {
			return nil, errors.New("the mailbox event socket path exists and is not a socket")
		}
		// connect(2) to a bound datagram socket succeeds; to a socket file nobody holds it is
		// refused. Only the latter is removed.
		if c, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: path, Net: "unixgram"}); err == nil {
			c.Close()
			return nil, ErrInUse
		}
		if err := os.Remove(path); err != nil {
			return nil, err
		}
	}
	old := syscall.Umask(0o177)
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: path, Net: "unixgram"})
	syscall.Umask(old)
	if err != nil {
		return nil, err
	}
	if err := os.Chmod(path, mode); err != nil {
		conn.Close()
		return nil, err
	}
	return &Listener{conn: conn, path: path}, nil
}

// Path is the socket path.
func (l *Listener) Path() string { return l.path }

// Received is the number of well-formed datagrams; Refused the number of datagrams dropped.
func (l *Listener) Received() int64 { return l.received.Load() }
func (l *Listener) Refused() int64  { return l.refused.Load() }

// Run reads datagrams until ctx ends or the socket is closed and calls fn with the AID of each
// well-formed one, in the reading goroutine. It closes and removes the socket on return.
func (l *Listener) Run(ctx context.Context, fn func(aid string)) error {
	go func() { <-ctx.Done(); l.conn.Close() }()
	defer os.Remove(l.path)
	buf := make([]byte, MaxDatagram+1)
	for {
		n, _, err := l.conn.ReadFromUnix(buf)
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return nil
			}
			return err
		}
		aid, ok := Parse(buf[:n])
		if !ok {
			l.refused.Add(1)
			continue
		}
		l.received.Add(1)
		fn(aid)
	}
}

// Close closes the socket and removes its file.
func (l *Listener) Close() error {
	err := l.conn.Close()
	os.Remove(l.path)
	return err
}
