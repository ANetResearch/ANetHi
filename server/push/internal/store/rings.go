package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"
)

// The ring store (ring.db) holds, for every phone that wants rings, the hashes of its ring
// tokens: hex(SHA-256(T)) for each ANet Inbox the phone is armed with (the feature ring of ANet
// Inbox 0.4.1). It is a file of its own, apart from push.db, so that anet-push 0.2 still opens
// the data directory after a rollback (push.db stays at schema 1). The relay never holds a ring
// token itself, nor the ring secret it is derived from: only the hash, which is all a lookup
// needs, and from which nobody can make a ring call.

// RingSchemaVersion is the PRAGMA user_version of ring.db.
const RingSchemaVersion = 1

// MaxRingsPerDevice bounds the ring hashes of one (AID, token): one per paired Inbox, two for an
// Inbox whose secret is being rotated.
const MaxRingsPerDevice = 8

// RingHashHex is the length of a ring hash: SHA-256 in lower-case hex.
const RingHashHex = 64

// ValidRingHash reports whether s is a ring hash: 64 lower-case hex characters.
func ValidRingHash(s string) bool {
	return len(s) == RingHashHex && strings.Trim(s, "0123456789abcdef") == ""
}

// Rings is the ring store.
type Rings struct {
	db  *sql.DB
	mu  sync.Mutex // serialises writers, as in Store
	now func() time.Time
}

// OpenRings opens (creating) ring.db at path.
func OpenRings(path string, now func() time.Time) (*Rings, error) {
	if now == nil {
		now = time.Now
	}
	db, err := sql.Open("sqlite", "file:"+path+"?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)&_pragma=synchronous(NORMAL)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	r := &Rings{db: db, now: now}
	if err := r.migrate(); err != nil {
		db.Close()
		return nil, err
	}
	return r, nil
}

// Close closes the database.
func (r *Rings) Close() error { return r.db.Close() }

func (r *Rings) migrate() error {
	var v int
	if err := r.db.QueryRow(`PRAGMA user_version`).Scan(&v); err != nil {
		return err
	}
	switch {
	case v == RingSchemaVersion:
		return nil
	case v != 0:
		return fmt.Errorf("%w (ring.db user_version %d, this build %d)", errSchema, v, RingSchemaVersion)
	}
	tx, err := r.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, q := range []string{
		`CREATE TABLE ring (hash TEXT PRIMARY KEY, aid TEXT NOT NULL, token TEXT NOT NULL, registered_at INTEGER NOT NULL)`,
		`CREATE INDEX idx_ring_device ON ring(aid, token)`,
		fmt.Sprintf(`PRAGMA user_version = %d`, RingSchemaVersion),
	} {
		if _, err := tx.Exec(q); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// SetRings makes hashes the ring hashes of the device (aid, token), exactly: hashes the device
// held and no longer names are removed, an empty list removes them all. A hash that another token
// of the same AID holds moves to this token (the app re-registered under a new APNs token). A
// hash that another AID holds stays with that AID; SetRings returns it in taken, in the order
// given, and the caller tells the phone, which then makes a new secret for that Inbox. The caller
// has checked the hashes (ValidRingHash, distinct, at most MaxRingsPerDevice).
func (r *Rings) SetRings(ctx context.Context, aid, token string, hashes []string) (taken []string, err error) {
	if len(hashes) > MaxRingsPerDevice {
		return nil, fmt.Errorf("store: at most %d rings per device", MaxRingsPerDevice)
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	now := r.now().UnixMilli()
	keep := map[string]bool{}
	for _, h := range hashes {
		var holder string
		err := tx.QueryRowContext(ctx, `SELECT aid FROM ring WHERE hash=?`, h).Scan(&holder)
		switch {
		case errors.Is(err, sql.ErrNoRows):
			if _, err := tx.ExecContext(ctx, `INSERT INTO ring(hash, aid, token, registered_at) VALUES(?,?,?,?)`, h, aid, token, now); err != nil {
				return nil, err
			}
		case err != nil:
			return nil, err
		case holder != aid:
			taken = append(taken, h)
			continue
		default:
			if _, err := tx.ExecContext(ctx, `UPDATE ring SET token=?, registered_at=? WHERE hash=?`, token, now, h); err != nil {
				return nil, err
			}
		}
		keep[h] = true
	}
	rows, err := tx.QueryContext(ctx, `SELECT hash FROM ring WHERE aid=? AND token=?`, aid, token)
	if err != nil {
		return nil, err
	}
	var drop []string
	for rows.Next() {
		var h string
		if err := rows.Scan(&h); err != nil {
			rows.Close()
			return nil, err
		}
		if !keep[h] {
			drop = append(drop, h)
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for _, h := range drop {
		if _, err := tx.ExecContext(ctx, `DELETE FROM ring WHERE hash=?`, h); err != nil {
			return nil, err
		}
	}
	return taken, tx.Commit()
}

// Lookup returns the device a ring hash belongs to.
func (r *Rings) Lookup(ctx context.Context, hash string) (aid, token string, ok bool, err error) {
	err = r.db.QueryRowContext(ctx, `SELECT aid, token FROM ring WHERE hash=?`, hash).Scan(&aid, &token)
	if errors.Is(err, sql.ErrNoRows) {
		return "", "", false, nil
	}
	return aid, token, err == nil, err
}

// RingsOf returns the ring hashes of the device (aid, token), sorted.
func (r *Rings) RingsOf(ctx context.Context, aid, token string) ([]string, error) {
	rows, err := r.db.QueryContext(ctx, `SELECT hash FROM ring WHERE aid=? AND token=? ORDER BY hash`, aid, token)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var h string
		if err := rows.Scan(&h); err != nil {
			return nil, err
		}
		out = append(out, h)
	}
	return out, rows.Err()
}

// DeleteDevice removes the rings of one device of aid, or of every device of aid when token is
// empty (unregister). It returns the number of rings removed.
func (r *Rings) DeleteDevice(ctx context.Context, aid, token string) (int64, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	var res sql.Result
	var err error
	if token == "" {
		res, err = r.db.ExecContext(ctx, `DELETE FROM ring WHERE aid=?`, aid)
	} else {
		res, err = r.db.ExecContext(ctx, `DELETE FROM ring WHERE aid=? AND token=?`, aid, token)
	}
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// DeleteToken removes the rings of an APNs token, whoever registered it (APNs said it is dead).
func (r *Rings) DeleteToken(ctx context.Context, token string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.ExecContext(ctx, `DELETE FROM ring WHERE token=?`, token)
	return err
}

// DeleteHash removes one ring (its device row is gone).
func (r *Rings) DeleteHash(ctx context.Context, hash string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.ExecContext(ctx, `DELETE FROM ring WHERE hash=?`, hash)
	return err
}

// Follow brings the rings in line with a registration of (aid, token) in push.db: a token that
// moved to aid loses the rings other AIDs registered for it (PutDevice moved the token), and the
// devices of aid that PutDevice dropped past MaxDevicesPerAID lose theirs. tokens are the tokens
// aid holds after the registration.
func (r *Rings) Follow(ctx context.Context, aid, token string, tokens []string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, `DELETE FROM ring WHERE token=? AND aid<>?`, token, aid); err != nil {
		return err
	}
	args := []any{aid}
	marks := make([]string, 0, len(tokens))
	for _, t := range tokens {
		args = append(args, t)
		marks = append(marks, "?")
	}
	q := `DELETE FROM ring WHERE aid=?`
	if len(marks) > 0 {
		q += ` AND token NOT IN (` + strings.Join(marks, ",") + `)`
	}
	if _, err := tx.ExecContext(ctx, q, args...); err != nil {
		return err
	}
	return tx.Commit()
}

// Count returns the number of rings, for the admin health.
func (r *Rings) Count(ctx context.Context) (n int, err error) {
	err = r.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM ring`).Scan(&n)
	return
}
