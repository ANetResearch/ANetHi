package store

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func ringHash(i int) string {
	h := sha256.Sum256([]byte(fmt.Sprint("ring", i)))
	return hex.EncodeToString(h[:])
}

func openRings(t *testing.T) (*Rings, string) {
	t.Helper()
	p := filepath.Join(t.TempDir(), "ring.db")
	r, err := OpenRings(p, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { r.Close() })
	return r, p
}

func TestRingSchema(t *testing.T) {
	r, p := openRings(t)
	var v int
	r.db.QueryRow(`PRAGMA user_version`).Scan(&v)
	if v != RingSchemaVersion {
		t.Fatalf("user_version %d", v)
	}
	var cols []string
	rows, _ := r.db.Query(`SELECT name FROM pragma_table_info('ring') ORDER BY cid`)
	for rows.Next() {
		var c string
		rows.Scan(&c)
		cols = append(cols, c)
	}
	rows.Close()
	if strings.Join(cols, ",") != "hash,aid,token,registered_at" {
		t.Fatalf("columns %v", cols)
	}
	var idx string
	r.db.QueryRow(`SELECT name FROM sqlite_master WHERE type='index' AND tbl_name='ring' AND name='idx_ring_device'`).Scan(&idx)
	if idx != "idx_ring_device" {
		t.Fatal("no index on (aid, token)")
	}
	r.Close()
	// reopens; another version is refused
	r2, err := OpenRings(p, nil)
	if err != nil {
		t.Fatal(err)
	}
	r2.db.Exec(`PRAGMA user_version = 2`)
	r2.Close()
	if _, err := OpenRings(p, nil); !errors.Is(err, errSchema) {
		t.Fatalf("opened a ring.db of another version: %v", err)
	}
}

// ring.db and push.db are separate: a push.db stays at schema 1 next to it.
func TestRingStoreIsApartFromPushDB(t *testing.T) {
	dir := t.TempDir()
	st, err := Open(filepath.Join(dir, "push.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	r, err := OpenRings(filepath.Join(dir, "ring.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	var v int
	st.db.QueryRow(`PRAGMA user_version`).Scan(&v)
	var n int
	st.db.QueryRow(`SELECT COUNT(*) FROM sqlite_master WHERE name='ring'`).Scan(&n)
	if v != SchemaVersion || n != 0 {
		t.Fatalf("push.db user_version %d, ring tables %d", v, n)
	}
}

func TestSetRings(t *testing.T) {
	r, _ := openRings(t)
	ctx := context.Background()
	h := []string{ringHash(0), ringHash(1), ringHash(2), ringHash(3)}
	taken, err := r.SetRings(ctx, "aid1", "tokA", []string{h[0], h[1]})
	if err != nil || len(taken) != 0 {
		t.Fatal(taken, err)
	}
	// replaced exactly
	r.SetRings(ctx, "aid1", "tokA", []string{h[1], h[2]})
	got, _ := r.RingsOf(ctx, "aid1", "tokA")
	want := []string{h[1], h[2]}
	if h[2] < h[1] {
		want = []string{h[2], h[1]}
	}
	if strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("%v", got)
	}
	// moves within one AID
	r.SetRings(ctx, "aid1", "tokB", []string{h[2]})
	if aid, tok, ok, _ := r.Lookup(ctx, h[2]); !ok || aid != "aid1" || tok != "tokB" {
		t.Fatal(aid, tok, ok)
	}
	if got, _ := r.RingsOf(ctx, "aid1", "tokA"); len(got) != 1 || got[0] != h[1] {
		t.Fatalf("%v", got)
	}
	// stays with its AID, reported taken
	taken, _ = r.SetRings(ctx, "aid2", "tokC", []string{h[3], h[1]})
	if len(taken) != 1 || taken[0] != h[1] {
		t.Fatalf("taken %v", taken)
	}
	if aid, _, _, _ := r.Lookup(ctx, h[1]); aid != "aid1" {
		t.Fatal(aid)
	}
	if got, _ := r.RingsOf(ctx, "aid2", "tokC"); len(got) != 1 || got[0] != h[3] {
		t.Fatalf("%v", got)
	}
	// none: all removed
	r.SetRings(ctx, "aid1", "tokA", nil)
	if got, _ := r.RingsOf(ctx, "aid1", "tokA"); len(got) != 0 {
		t.Fatalf("%v", got)
	}
	// at most MaxRingsPerDevice
	many := make([]string, MaxRingsPerDevice+1)
	for i := range many {
		many[i] = ringHash(100 + i)
	}
	if _, err := r.SetRings(ctx, "aid3", "tokD", many); err == nil {
		t.Fatal("accepted more than the limit")
	}
	if _, err := r.SetRings(ctx, "aid3", "tokD", many[:MaxRingsPerDevice]); err != nil {
		t.Fatal(err)
	}
}

func TestRingDeletions(t *testing.T) {
	r, _ := openRings(t)
	ctx := context.Background()
	r.SetRings(ctx, "aid1", "tokA", []string{ringHash(0)})
	r.SetRings(ctx, "aid1", "tokB", []string{ringHash(1)})
	r.SetRings(ctx, "aid2", "tokC", []string{ringHash(2)})
	r.SetRings(ctx, "aid3", "tokC", []string{ringHash(3)}) // a token two AIDs claim, before Follow
	count := func() int { n, _ := r.Count(ctx); return n }
	if n, _ := r.DeleteDevice(ctx, "aid1", "tokA"); n != 1 || count() != 3 {
		t.Fatal(n, count())
	}
	if err := r.DeleteToken(ctx, "tokC"); err != nil || count() != 1 {
		t.Fatal(err, count())
	}
	if n, _ := r.DeleteDevice(ctx, "aid1", ""); n != 1 || count() != 0 {
		t.Fatal(n, count())
	}
	// Follow: the token moved to aid5; aid5's dropped device loses its rings
	r.SetRings(ctx, "aid4", "tokE", []string{ringHash(4)})
	r.SetRings(ctx, "aid5", "tokE", []string{ringHash(5)})
	r.SetRings(ctx, "aid5", "tokOld", []string{ringHash(6)})
	r.SetRings(ctx, "aid5", "tokKeep", []string{ringHash(7)})
	if err := r.Follow(ctx, "aid5", "tokE", []string{"tokE", "tokKeep"}); err != nil {
		t.Fatal(err)
	}
	for i, want := range map[int]bool{4: false, 5: true, 6: false, 7: true} {
		if _, _, ok, _ := r.Lookup(ctx, ringHash(i)); ok != want {
			t.Errorf("ring %d present=%v", i, ok)
		}
	}
	if err := r.Follow(ctx, "aid5", "tokE", nil); err != nil || count() != 0 {
		t.Fatal(err, count())
	}
	if err := r.DeleteHash(ctx, ringHash(9)); err != nil {
		t.Fatal(err)
	}
}

func TestValidRingHash(t *testing.T) {
	h := ringHash(0)
	for s, ok := range map[string]bool{h: true, strings.ToUpper(h): false, h[:63]: false, h + "a": false, "": false, strings.Repeat("g", 64): false} {
		if ValidRingHash(s) != ok {
			t.Errorf("%q", s)
		}
	}
}
