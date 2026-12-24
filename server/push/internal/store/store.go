// Package store keeps what anet-push remembers: which device tokens belong to which AID, their
// Live Activity tokens, and how far the mailbox watcher has read. One SQLite file, owned by the
// anet-push user. It holds AIDs and APNs tokens in clear (it has to send to them); it never holds
// message content, because the relay never sees any.
package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	_ "modernc.org/sqlite"
)

// SchemaVersion is the PRAGMA user_version this build writes and accepts.
const SchemaVersion = 1

// Envs are the APNs environments a token belongs to.
const (
	EnvSandbox    = "sandbox"
	EnvProduction = "production"
)

// Topics a device can subscribe to.
const (
	TopicWake  = "wake"  // silent content-available push
	TopicAlert = "alert" // alert push with mutable-content, generic text
)

// MaxDevicesPerAID bounds one AID's tokens; the oldest registration is dropped past it.
const MaxDevicesPerAID = 5

// Device is one registered app install.
type Device struct {
	AID          string
	Token        string // hex APNs device token
	Env          string
	Wake, Alert  bool
	LAStartToken string // hex push-to-start token, may be empty
	RegisteredAt time.Time
}

// LiveActivity is the update token of one Live Activity of an AID.
type LiveActivity struct {
	AID, RunID, Token, Env string
	ExpiresAt              time.Time
}

// Store is the SQLite store.
type Store struct {
	db  *sql.DB
	mu  sync.Mutex // serialises writers; modernc's pool would otherwise trip over SQLITE_BUSY
	now func() time.Time
}

// Open opens (creating) the database file at path.
func Open(path string, now func() time.Time) (*Store, error) {
	if now == nil {
		now = time.Now
	}
	db, err := sql.Open("sqlite", "file:"+path+"?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)&_pragma=synchronous(NORMAL)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	s := &Store{db: db, now: now}
	if err := s.migrate(); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

// Close closes the database.
func (s *Store) Close() error { return s.db.Close() }

var errSchema = errors.New("store: database written by another version of anet-push")

func (s *Store) migrate() error {
	var v int
	if err := s.db.QueryRow(`PRAGMA user_version`).Scan(&v); err != nil {
		return err
	}
	switch {
	case v == SchemaVersion:
		return nil
	case v != 0:
		return fmt.Errorf("%w (user_version %d, this build %d)", errSchema, v, SchemaVersion)
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, q := range []string{
		`CREATE TABLE device (
		   aid TEXT NOT NULL, token TEXT NOT NULL, env TEXT NOT NULL,
		   wake INTEGER NOT NULL, alert INTEGER NOT NULL, la_start TEXT NOT NULL DEFAULT '',
		   registered_at INTEGER NOT NULL,
		   PRIMARY KEY (aid, token))`,
		`CREATE INDEX idx_device_token ON device(token)`,
		`CREATE TABLE live_activity (
		   aid TEXT NOT NULL, run_id TEXT NOT NULL, token TEXT NOT NULL, env TEXT NOT NULL, expires_at INTEGER NOT NULL,
		   PRIMARY KEY (aid, run_id))`,
		`CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)`,
	} {
		if _, err := tx.Exec(q); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(fmt.Sprintf(`PRAGMA user_version = %d`, SchemaVersion)); err != nil {
		return err
	}
	return tx.Commit()
}

// PutDevice registers d, replacing the row with the same (AID, token). A token that belonged to
// another AID moves: one app install has one owner, so the former owner stops being pushed to.
// Past MaxDevicesPerAID the oldest registration of the AID is dropped.
func (s *Store) PutDevice(ctx context.Context, d Device) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, `DELETE FROM device WHERE token=? AND aid<>?`, d.Token, d.AID); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `INSERT OR REPLACE INTO device(aid, token, env, wake, alert, la_start, registered_at)
		VALUES(?,?,?,?,?,?,?)`, d.AID, d.Token, d.Env, b2i(d.Wake), b2i(d.Alert), d.LAStartToken, s.now().UnixMilli()); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM device WHERE aid=? AND token NOT IN
		(SELECT token FROM device WHERE aid=? ORDER BY registered_at DESC, rowid DESC LIMIT ?)`,
		d.AID, d.AID, MaxDevicesPerAID); err != nil {
		return err
	}
	return tx.Commit()
}

// DeleteDevice removes one token of aid, or all of them (and every Live Activity) when token is
// empty. It returns the number of device rows removed.
func (s *Store) DeleteDevice(ctx context.Context, aid, token string) (int64, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var res sql.Result
	var err error
	if token == "" {
		if _, err = s.db.ExecContext(ctx, `DELETE FROM live_activity WHERE aid=?`, aid); err != nil {
			return 0, err
		}
		res, err = s.db.ExecContext(ctx, `DELETE FROM device WHERE aid=?`, aid)
	} else {
		res, err = s.db.ExecContext(ctx, `DELETE FROM device WHERE aid=? AND token=?`, aid, token)
	}
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// DeleteToken removes a token APNs said is dead, whoever owned it.
func (s *Store) DeleteToken(ctx context.Context, token string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.db.ExecContext(ctx, `DELETE FROM device WHERE token=?`, token); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx, `DELETE FROM live_activity WHERE token=?`, token)
	return err
}

// Devices returns the devices of aid.
func (s *Store) Devices(ctx context.Context, aid string) ([]Device, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT aid, token, env, wake, alert, la_start, registered_at
		FROM device WHERE aid=? ORDER BY registered_at, rowid`, aid)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Device
	for rows.Next() {
		var d Device
		var w, a int
		var at int64
		if err := rows.Scan(&d.AID, &d.Token, &d.Env, &w, &a, &d.LAStartToken, &at); err != nil {
			return nil, err
		}
		d.Wake, d.Alert, d.RegisteredAt = w != 0, a != 0, time.UnixMilli(at)
		out = append(out, d)
	}
	return out, rows.Err()
}

// Device returns the device (aid, token); ok is false when it is not registered.
func (s *Store) Device(ctx context.Context, aid, token string) (Device, bool, error) {
	d := Device{AID: aid, Token: token}
	var w, a int
	var at int64
	err := s.db.QueryRowContext(ctx, `SELECT env, wake, alert, la_start, registered_at FROM device WHERE aid=? AND token=?`,
		aid, token).Scan(&d.Env, &w, &a, &d.LAStartToken, &at)
	if errors.Is(err, sql.ErrNoRows) {
		return d, false, nil
	}
	if err != nil {
		return d, false, err
	}
	d.Wake, d.Alert, d.RegisteredAt = w != 0, a != 0, time.UnixMilli(at)
	return d, true, nil
}

// HasAID reports whether aid has any device.
func (s *Store) HasAID(ctx context.Context, aid string) (bool, error) {
	var one int
	err := s.db.QueryRowContext(ctx, `SELECT 1 FROM device WHERE aid=? LIMIT 1`, aid).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}

// PutLiveActivity stores the update token of a run; a zero-or-past expiry deletes it.
func (s *Store) PutLiveActivity(ctx context.Context, la LiveActivity) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !la.ExpiresAt.After(s.now()) {
		_, err := s.db.ExecContext(ctx, `DELETE FROM live_activity WHERE aid=? AND run_id=?`, la.AID, la.RunID)
		return err
	}
	if _, err := s.db.ExecContext(ctx, `DELETE FROM live_activity WHERE expires_at<=?`, s.now().UnixMilli()); err != nil {
		return err
	}
	// At most 32 runs per AID: drop the soonest to expire.
	if _, err := s.db.ExecContext(ctx, `INSERT OR REPLACE INTO live_activity(aid, run_id, token, env, expires_at) VALUES(?,?,?,?,?)`,
		la.AID, la.RunID, la.Token, la.Env, la.ExpiresAt.UnixMilli()); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx, `DELETE FROM live_activity WHERE aid=? AND run_id NOT IN
		(SELECT run_id FROM live_activity WHERE aid=? ORDER BY expires_at DESC LIMIT 32)`, la.AID, la.AID)
	return err
}

// LiveActivity returns the unexpired update token of aid's run.
func (s *Store) LiveActivity(ctx context.Context, aid, runID string) (LiveActivity, bool, error) {
	la := LiveActivity{AID: aid, RunID: runID}
	var exp int64
	err := s.db.QueryRowContext(ctx, `SELECT token, env, expires_at FROM live_activity WHERE aid=? AND run_id=? AND expires_at>?`,
		aid, runID, s.now().UnixMilli()).Scan(&la.Token, &la.Env, &exp)
	if errors.Is(err, sql.ErrNoRows) {
		return la, false, nil
	}
	la.ExpiresAt = time.UnixMilli(exp)
	return la, err == nil, err
}

// DeleteLiveActivity removes one run's token.
func (s *Store) DeleteLiveActivity(ctx context.Context, aid, runID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, err := s.db.ExecContext(ctx, `DELETE FROM live_activity WHERE aid=? AND run_id=?`, aid, runID)
	return err
}

// Meta reads a key; ok is false when it is not set.
func (s *Store) Meta(ctx context.Context, key string) (string, bool, error) {
	var v string
	err := s.db.QueryRowContext(ctx, `SELECT value FROM meta WHERE key=?`, key).Scan(&v)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	return v, err == nil, err
}

// SetMeta writes a key.
func (s *Store) SetMeta(ctx context.Context, key, value string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, err := s.db.ExecContext(ctx, `INSERT OR REPLACE INTO meta(key, value) VALUES(?,?)`, key, value)
	return err
}

// Counts returns the number of devices and Live Activity rows, for the health check.
func (s *Store) Counts(ctx context.Context) (devices, activities int, err error) {
	if err = s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM device`).Scan(&devices); err != nil {
		return
	}
	err = s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM live_activity`).Scan(&activities)
	return
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}

// MaxTokenHex is the longest token accepted, in hex characters. A device token is 32 bytes on a
// phone today, but Apple does not promise a length: a simulator's device token is 80 bytes and
// its Live Activity push-to-start token 128 bytes (seen 2026-12-03, Xcode 27.2), which the
// earlier cap of 200 characters refused, taking the whole registration down with it.
const MaxTokenHex = 512

// ValidToken reports whether s looks like an APNs device or activity token: lower-case hex,
// 64 to MaxTokenHex characters.
func ValidToken(s string) bool {
	if len(s) < 64 || len(s) > MaxTokenHex || len(s)%2 != 0 {
		return false
	}
	return strings.Trim(s, "0123456789abcdef") == ""
}
