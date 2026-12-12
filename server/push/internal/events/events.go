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
	"fmt"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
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
	ino      uint64   // inode of the socket this listener bound: only that file is ever removed
	lock     *os.File // exclusive flock on <path>.lock, held while the listener exists
	received atomic.Int64
	refused  atomic.Int64
	once     sync.Once
}

// ErrInUse: another process holds the mailbox event socket, or its path cannot be judged safe to
// replace.
var ErrInUse = errors.New("another process holds the mailbox event socket")

// Listen binds a Unix datagram socket at path with file mode mode.
//
// Rules (security review F1, F2):
//   - The directory holding path must be owned by this process's user and writable by no one
//     else, so no other user can bind the path first or swap the file.
//   - An exclusive flock on <path>.lock is held for the listener's life: a second relay fails
//     with ErrInUse, and two starts cannot race through the check below.
//   - A file already at path is removed only when it is a socket owned by this user that refuses
//     connections (ECONNREFUSED: nobody holds it). A socket that accepts the connection, one of
//     another type (EPROTOTYPE), one this user may not write (EACCES), one owned by another user,
//     or any other file is never removed: ErrInUse or an error.
func Listen(path string, mode os.FileMode) (*Listener, error) {
	dir := filepath.Dir(path)
	di, err := os.Lstat(dir)
	if err != nil {
		return nil, err
	}
	if st, ok := di.Sys().(*syscall.Stat_t); !ok || !di.IsDir() || int(st.Uid) != os.Geteuid() || di.Mode().Perm()&0o022 != 0 {
		return nil, fmt.Errorf("the directory %s must be owned by this user and writable by no one else: give the event socket a directory of its own", dir)
	}
	lock, err := os.OpenFile(path+".lock", os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0o600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		lock.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return nil, ErrInUse
		}
		return nil, err
	}
	l, err := bind(path, mode)
	if err != nil {
		lock.Close()
		return nil, err
	}
	l.lock = lock
	return l, nil
}

func bind(path string, mode os.FileMode) (*Listener, error) {
	if fi, err := os.Lstat(path); err == nil {
		st, ok := fi.Sys().(*syscall.Stat_t)
		if fi.Mode()&os.ModeSocket == 0 || !ok {
			return nil, errors.New("the mailbox event socket path exists and is not a socket")
		}
		if int(st.Uid) != os.Geteuid() {
			return nil, fmt.Errorf("%w: the socket at the path belongs to another user", ErrInUse)
		}
		c, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: path, Net: "unixgram"})
		if err == nil {
			c.Close()
			return nil, ErrInUse
		}
		if !errors.Is(err, syscall.ECONNREFUSED) {
			return nil, fmt.Errorf("%w: %v", ErrInUse, err)
		}
		if err := os.Remove(path); err != nil {
			return nil, err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	old := syscall.Umask(0o177)
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: path, Net: "unixgram"})
	syscall.Umask(old)
	if err != nil {
		return nil, err
	}
	fail := func(err error) (*Listener, error) { conn.Close(); return nil, err }
	if err := os.Chmod(path, mode); err != nil {
		return fail(err)
	}
	fi, err := os.Lstat(path)
	if err != nil {
		return fail(err)
	}
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok {
		return fail(errors.New("no inode for the mailbox event socket"))
	}
	return &Listener{conn: conn, path: path, ino: st.Ino}, nil
}

// Path is the socket path.
func (l *Listener) Path() string { return l.path }

// Gid is the group of the bound socket file (the deployment checks it against the sink's group).
func (l *Listener) Gid() (int, error) {
	fi, err := os.Lstat(l.path)
	if err != nil {
		return -1, err
	}
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok {
		return -1, errors.New("no owner for the mailbox event socket")
	}
	return int(st.Gid), nil
}

// Received is the number of well-formed datagrams; Refused the number of datagrams dropped.
func (l *Listener) Received() int64 { return l.received.Load() }
func (l *Listener) Refused() int64  { return l.refused.Load() }

// Run reads datagrams until ctx ends or the socket is closed and calls fn with the AID of each
// well-formed one, in the reading goroutine. It closes the listener on return.
func (l *Listener) Run(ctx context.Context, fn func(aid string)) error {
	go func() { <-ctx.Done(); l.conn.Close() }()
	defer l.Close()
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

// Close closes the socket, removes its file if it is still the one this listener bound, and
// releases the lock. Idempotent.
func (l *Listener) Close() error {
	var err error
	l.once.Do(func() {
		err = l.conn.Close()
		if fi, e := os.Lstat(l.path); e == nil {
			if st, ok := fi.Sys().(*syscall.Stat_t); ok && st.Ino == l.ino && fi.Mode()&os.ModeSocket != 0 {
				os.Remove(l.path)
			}
		}
		if l.lock != nil {
			l.lock.Close() // releases the flock; the lock file stays (removing it would race a new start)
		}
	})
	return err
}
