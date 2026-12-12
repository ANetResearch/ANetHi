// Package hubdb reads the mailbox of an anet-hub, read-only, to learn that mail arrived.
//
// The hub keeps queued envelopes in relay_message (ANetHub internal/aghub/relay.go, relayTables).
// This package reads only id and to_aid of rows that are still live: never the payload, never
// the digest, never the capability. It refuses to run on any schema it was not written against.
package hubdb

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"time"

	_ "modernc.org/sqlite"
)

// SupportedUserVersion is the newest PRAGMA user_version this build reads: 4, the hub.db of
// anet-hub 0.4.0 (connectivity v2: new tables, relay_message unchanged). 3 (anet-hub 0.3.x) is
// read as well, so the relay keeps working while a hub is upgraded under it. Any other value is
// refused; the column check of Check applies to both.
const SupportedUserVersion = 4

// supportedUserVersions are the PRAGMA user_version values Check accepts.
var supportedUserVersions = map[int]bool{3: true, 4: true}

// Event is one queued message: its mailbox row id and the AID it is addressed to.
type Event struct {
	ID  int64  `json:"id"`
	AID string `json:"aid"`
}

// Source is something that can tell which mail is waiting.
type Source interface {
	// Check verifies the schema; a non-nil error means "do not read".
	Check(ctx context.Context) error
	// MaxID is the largest relay_message id ever issued (AUTOINCREMENT never reuses one), or 0.
	MaxID(ctx context.Context) (int64, error)
	// Since lists live rows with id > after, in id order, at most limit.
	Since(ctx context.Context, after int64, limit int) ([]Event, error)
}

// ErrSchema marks a database this package refuses to read.
var ErrSchema = errors.New("hubdb: unsupported hub.db schema")

// requiredColumns are the columns Since uses, with the SQLite type the hub declares.
var requiredColumns = map[string]string{
	"id": "INTEGER", "to_aid": "TEXT", "created_at": "INTEGER", "exp": "INTEGER",
}

// Reader reads a hub.db file.
type Reader struct {
	db  *sql.DB
	now func() time.Time
}

// URI is the SQLite URI Open uses: read-only, query_only, with a busy timeout. It is NOT
// immutable: immutable=1 would ignore the WAL and show a stale mailbox.
func URI(path string) string {
	return "file:" + (&url.URL{Path: path}).EscapedPath() +
		"?mode=ro&_pragma=busy_timeout(3000)&_pragma=query_only(1)"
}

// Open opens path read-only. It does not create anything.
func Open(path string) (*Reader, error) {
	db, err := sql.Open("sqlite", URI(path))
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(2)
	return &Reader{db: db, now: time.Now}, nil
}

// Close closes the database.
func (r *Reader) Close() error { return r.db.Close() }

// Check implements Source.
func (r *Reader) Check(ctx context.Context) error {
	var v int
	if err := r.db.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&v); err != nil {
		return err
	}
	if !supportedUserVersions[v] {
		return fmt.Errorf("%w: user_version %d, this build reads 3 and 4", ErrSchema, v)
	}
	var seq int
	if err := r.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE name='sqlite_sequence'`).Scan(&seq); err != nil {
		return err
	}
	if seq == 0 {
		return fmt.Errorf("%w: relay_message is not AUTOINCREMENT", ErrSchema)
	}
	rows, err := r.db.QueryContext(ctx, `SELECT name, type, pk FROM pragma_table_info('relay_message')`)
	if err != nil {
		return err
	}
	defer rows.Close()
	got := map[string]string{}
	pk := ""
	for rows.Next() {
		var name, typ string
		var isPK int
		if err := rows.Scan(&name, &typ, &isPK); err != nil {
			return err
		}
		got[name] = typ
		if isPK == 1 {
			pk = name
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	for col, typ := range requiredColumns {
		if got[col] != typ {
			return fmt.Errorf("%w: relay_message.%s is %q, want %q", ErrSchema, col, got[col], typ)
		}
	}
	if pk != "id" {
		return fmt.Errorf("%w: relay_message primary key is %q, want id", ErrSchema, pk)
	}
	return nil
}

// UserVersion returns the PRAGMA user_version of the database.
func (r *Reader) UserVersion(ctx context.Context) (int, error) {
	var v int
	err := r.db.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&v)
	return v, err
}

// MaxID implements Source. sqlite_sequence holds the largest id ever issued, so a mailbox that
// was just emptied by acks does not look like a rewound database.
func (r *Reader) MaxID(ctx context.Context) (int64, error) {
	var n sql.NullInt64
	err := r.db.QueryRowContext(ctx, `SELECT seq FROM sqlite_sequence WHERE name='relay_message'`).Scan(&n)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	return n.Int64, nil
}

// Since implements Source.
func (r *Reader) Since(ctx context.Context, after int64, limit int) ([]Event, error) {
	if limit <= 0 || limit > 1000 {
		limit = 1000
	}
	rows, err := r.db.QueryContext(ctx,
		`SELECT id, to_aid FROM relay_message WHERE id>? AND (exp IS NULL OR exp>?) ORDER BY id LIMIT ?`,
		after, r.now().UnixMilli(), limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Event
	for rows.Next() {
		var e Event
		if err := rows.Scan(&e.ID, &e.AID); err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}
