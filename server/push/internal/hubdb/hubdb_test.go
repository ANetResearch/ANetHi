package hubdb

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	_ "modernc.org/sqlite"
)

// hubSchema is relay_message as ANetHub 0.3.3 creates it (internal/aghub/relay.go relayTables).
const hubSchema = `CREATE TABLE relay_message (
	   id INTEGER PRIMARY KEY AUTOINCREMENT,
	   rid BLOB NOT NULL UNIQUE,
	   to_aid TEXT NOT NULL,
	   env_digest BLOB NOT NULL,
	   class INTEGER NOT NULL,
	   cap_id BLOB,
	   size INTEGER NOT NULL,
	   created_at INTEGER NOT NULL,
	   exp INTEGER,
	   payload BLOB NOT NULL,
	   UNIQUE(to_aid, env_digest)
	 )`

// fakeHub is a hub.db written the way the hub writes it: WAL, user_version 3, and a writer
// connection that stays open.
type fakeHub struct {
	t    *testing.T
	path string
	db   *sql.DB
	n    int
}

func newHub(t *testing.T, version int) *fakeHub {
	t.Helper()
	path := filepath.Join(t.TempDir(), "hub.db")
	db, err := sql.Open("sqlite", "file:"+path+"?_pragma=journal_mode(WAL)")
	if err != nil {
		t.Fatal(err)
	}
	db.SetMaxOpenConns(1)
	t.Cleanup(func() { db.Close() })
	for _, q := range []string{hubSchema, `PRAGMA user_version = ` + string(rune('0'+version))} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	return &fakeHub{t: t, path: path, db: db}
}

func (h *fakeHub) add(to string, exp any) int64 {
	h.t.Helper()
	h.n++
	res, err := h.db.Exec(`INSERT INTO relay_message(rid, to_aid, env_digest, class, size, created_at, exp, payload) VALUES(?,?,?,?,?,?,?,?)`,
		[]byte{byte(h.n), 1}, to, []byte{byte(h.n), 2}, 1, 10, time.Now().UnixMilli(), exp, []byte("SEALED-SECRET-PAYLOAD"))
	if err != nil {
		h.t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	return id
}

func open(t *testing.T, path string) *Reader {
	t.Helper()
	r, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { r.Close() })
	return r
}

func TestSinceSeesWhatTheHubWritesNow(t *testing.T) {
	ctx := context.Background()
	h := newHub(t, 3)
	r := open(t, h.path)
	if err := r.Check(ctx); err != nil {
		t.Fatal(err)
	}
	if n, err := r.MaxID(ctx); err != nil || n != 0 {
		t.Fatalf("empty hub: %d %v", n, err)
	}
	a := h.add("aidA", nil)
	b := h.add("aidB", time.Now().Add(time.Hour).UnixMilli())
	h.add("aidA", time.Now().Add(-time.Hour).UnixMilli()) // already expired
	evs, err := r.Since(ctx, 0, 100)
	if err != nil {
		t.Fatal(err)
	}
	if len(evs) != 2 || evs[0] != (Event{a, "aidA"}) || evs[1] != (Event{b, "aidB"}) {
		t.Fatalf("%+v", evs)
	}
	// WAL: a commit made after the reader opened is seen without reopening
	c := h.add("aidC", nil)
	evs, _ = r.Since(ctx, b, 100)
	if len(evs) != 1 || evs[0].ID != c {
		t.Fatalf("%+v", evs)
	}
	if n, _ := r.MaxID(ctx); n != c {
		t.Fatalf("max %d want %d", n, c)
	}
	if evs, _ := r.Since(ctx, c, 100); len(evs) != 0 {
		t.Fatalf("%+v", evs)
	}
	if evs, _ := r.Since(ctx, 0, 1); len(evs) != 1 {
		t.Fatalf("limit ignored: %+v", evs)
	}
}

func TestMaxIDSurvivesAcks(t *testing.T) {
	ctx := context.Background()
	h := newHub(t, 3)
	r := open(t, h.path)
	last := h.add("a", nil)
	h.add("a", nil)
	if _, err := h.db.Exec(`DELETE FROM relay_message`); err != nil { // everything acked
		t.Fatal(err)
	}
	n, err := r.MaxID(ctx)
	if err != nil || n != last+1 {
		t.Fatalf("max after acks: %d (want %d) %v", n, last+1, err)
	}
}

func TestReaderCannotWrite(t *testing.T) {
	h := newHub(t, 3)
	h.add("a", nil)
	r := open(t, h.path)
	if _, err := r.db.Exec(`DELETE FROM relay_message`); err == nil {
		t.Fatal("the reader deleted a mailbox row")
	}
	if _, err := r.db.Exec(`INSERT INTO relay_message(rid,to_aid,env_digest,class,size,created_at,payload) VALUES(x'09','x',x'09',1,1,1,x'00')`); err == nil {
		t.Fatal("the reader inserted a mailbox row")
	}
}

func TestOpenDoesNotCreate(t *testing.T) {
	path := filepath.Join(t.TempDir(), "hub.db")
	r := open(t, path)
	if err := r.Check(context.Background()); err == nil {
		t.Fatal("Check passed on a missing file")
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatal("reading created hub.db")
	}
}

func TestRefusesUnknownSchemas(t *testing.T) {
	ctx := context.Background()
	for _, v := range []int{0, 2, 5, 9} {
		h := newHub(t, v)
		err := open(t, h.path).Check(ctx)
		if !errors.Is(err, ErrSchema) || !strings.Contains(err.Error(), "user_version") {
			t.Errorf("user_version %d: %v", v, err)
		}
	}
	// right version, wrong shape: a column renamed, a type changed, a table that is not AUTOINCREMENT
	for _, version := range []string{"3", "4"} {
		for name, ddl := range map[string]string{
			"renamed":  strings.ReplaceAll(hubSchema, "to_aid", "recipient"),
			"retyped":  strings.Replace(hubSchema, "created_at INTEGER", "created_at TEXT", 1),
			"no auto":  strings.Replace(hubSchema, "INTEGER PRIMARY KEY AUTOINCREMENT", "INTEGER PRIMARY KEY", 1),
			"no table": `CREATE TABLE other(x)`,
		} {
			path := filepath.Join(t.TempDir(), "hub.db")
			db, _ := sql.Open("sqlite", "file:"+path+"?_pragma=journal_mode(WAL)")
			db.SetMaxOpenConns(1)
			for _, q := range []string{ddl, `PRAGMA user_version = ` + version} {
				if _, err := db.Exec(q); err != nil {
					t.Fatalf("%s: %v", name, err)
				}
			}
			err := open(t, path).Check(ctx)
			if err == nil || (name != "no table" && !errors.Is(err, ErrSchema)) {
				t.Errorf("v%s %s: %v", version, name, err)
			}
			db.Close()
		}
	}
}

// anet-hub 0.4.0 (connectivity v2) writes user_version 4 with relay_message unchanged; 0.3.x
// writes 3. Both are read the same way, so the relay keeps waking phones across the upgrade.
func TestReadsSchemasThreeAndFour(t *testing.T) {
	ctx := context.Background()
	for _, v := range []int{3, 4} {
		h := newHub(t, v)
		h.add("bafyreihnnooeomsi5widaw5oc2xiisivmuipzalyxxb7mybqwu4uj7ipay", nil)
		r := open(t, h.path)
		if err := r.Check(ctx); err != nil {
			t.Fatalf("user_version %d refused: %v", v, err)
		}
		got, err := r.UserVersion(ctx)
		if err != nil || got != v {
			t.Fatalf("UserVersion = %d, %v; want %d", got, err, v)
		}
		evs, err := r.Since(ctx, 0, 10)
		if err != nil || len(evs) != 1 {
			t.Fatalf("user_version %d: Since = %v, %v", v, evs, err)
		}
	}
}

// The deployed reader runs on a read-only mount (ProtectSystem=strict): it cannot create or
// write the -shm file. With the hub's -wal and -shm present and only readable, it must still read.
func TestReadsWithReadOnlyWalIndex(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root ignores file modes")
	}
	ctx := context.Background()
	h := newHub(t, 3)
	h.add("aidA", nil)
	for _, f := range []string{"hub.db", "hub.db-wal", "hub.db-shm"} {
		p := filepath.Join(filepath.Dir(h.path), f)
		if _, err := os.Stat(p); err != nil {
			t.Fatalf("hub left no %s: %v", f, err)
		}
		if err := os.Chmod(p, 0o444); err != nil {
			t.Fatal(err)
		}
	}
	dir := filepath.Dir(h.path)
	if err := os.Chmod(dir, 0o555); err != nil { // as on a read-only mount: nothing can be created
		t.Fatal(err)
	}
	t.Cleanup(func() { os.Chmod(dir, 0o755) })
	r := open(t, h.path)
	if err := r.Check(ctx); err != nil {
		t.Fatalf("read-only shm: %v", err)
	}
	evs, err := r.Since(ctx, 0, 10)
	if err != nil || len(evs) != 1 {
		t.Fatalf("%+v %v", evs, err)
	}
}

func TestNeverReadsPayload(t *testing.T) {
	// Since selects id and to_aid only; this guards the SQL text itself.
	b, err := os.ReadFile("hubdb.go")
	if err != nil {
		t.Fatal(err)
	}
	for _, line := range strings.Split(string(b), "\n") {
		if strings.Contains(line, "FROM relay_message") && strings.Contains(strings.ToLower(line), "payload") {
			t.Fatalf("a query names the payload column: %s", line)
		}
	}
}

// While the hub is down its -wal and -shm files are gone; a reader that cannot create them
// reports an error and recovers by itself when the hub is back, without being restarted.
func TestReaderRecoversWhenHubRestarts(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root ignores file modes")
	}
	ctx := context.Background()
	h := newHub(t, 3)
	h.add("aidA", nil)
	dir := filepath.Dir(h.path)
	r := open(t, h.path)
	if err := r.Check(ctx); err != nil {
		t.Fatal(err)
	}
	h.db.Close() // the hub exits: the last connection checkpoints and removes -wal and -shm
	os.Chmod(dir, 0o555)
	t.Cleanup(func() { os.Chmod(dir, 0o755) })
	_, err := r.Since(ctx, 0, 10)
	t.Logf("while the hub is down and the directory is read-only: err=%v", err)
	os.Chmod(dir, 0o755)
	db, err := sql.Open("sqlite", "file:"+h.path+"?_pragma=journal_mode(WAL)")
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(`SELECT 1`); err != nil {
		t.Fatal(err)
	}
	os.Chmod(dir, 0o555)
	evs, err := r.Since(ctx, 0, 10)
	if err != nil || len(evs) != 1 {
		t.Fatalf("after the hub came back: %+v %v", evs, err)
	}
}
