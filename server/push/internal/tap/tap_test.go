package tap

import (
	"context"
	"errors"
	"net"
	"net/http"
	"path/filepath"
	"testing"

	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
)

type fakeSrc struct {
	checkErr error
	max      int64
	evs      []hubdb.Event
	gotAfter int64
	gotLimit int
}

func (f *fakeSrc) Check(context.Context) error          { return f.checkErr }
func (f *fakeSrc) MaxID(context.Context) (int64, error) { return f.max, nil }
func (f *fakeSrc) Since(_ context.Context, after int64, limit int) ([]hubdb.Event, error) {
	f.gotAfter, f.gotLimit = after, limit
	return f.evs, nil
}

func serve(t *testing.T, src hubdb.Source) *Client {
	t.Helper()
	sock := filepath.Join(t.TempDir(), "tap.sock")
	l, err := net.Listen("unix", sock)
	if err != nil {
		t.Fatal(err)
	}
	hs := &http.Server{Handler: Handler(src)}
	go hs.Serve(l)
	t.Cleanup(func() { hs.Close() })
	return NewClient(sock)
}

func TestRoundTrip(t *testing.T) {
	ctx := context.Background()
	f := &fakeSrc{max: 42, evs: []hubdb.Event{{ID: 41, AID: "a"}, {ID: 42, AID: "b"}}}
	c := serve(t, f)
	if err := c.Check(ctx); err != nil {
		t.Fatal(err)
	}
	if n, err := c.MaxID(ctx); err != nil || n != 42 {
		t.Fatalf("%d %v", n, err)
	}
	evs, err := c.Since(ctx, 40, 500)
	if err != nil || len(evs) != 2 || evs[1] != (hubdb.Event{ID: 42, AID: "b"}) {
		t.Fatalf("%+v %v", evs, err)
	}
	if f.gotAfter != 40 || f.gotLimit != 500 {
		t.Fatalf("the query did not arrive: %d %d", f.gotAfter, f.gotLimit)
	}
	f.evs = nil
	if evs, err := c.Since(ctx, 99, 5); err != nil || evs == nil || len(evs) != 0 {
		t.Fatalf("%+v %v", evs, err)
	}
}

func TestSchemaRefusalCrossesTheSocket(t *testing.T) {
	c := serve(t, &fakeSrc{checkErr: errors.Join(hubdb.ErrSchema, errors.New("user_version 4"))})
	err := c.Check(context.Background())
	if !errors.Is(err, hubdb.ErrSchema) {
		t.Fatalf("%v", err)
	}
}

func TestOtherErrorsAreNotSchemaErrors(t *testing.T) {
	c := serve(t, &fakeSrc{checkErr: errors.New("disk")})
	if err := c.Check(context.Background()); err == nil || errors.Is(err, hubdb.ErrSchema) {
		t.Fatalf("%v", err)
	}
}

func TestBadQueryAndNoSocket(t *testing.T) {
	c := serve(t, &fakeSrc{})
	_, st, _ := c.get(context.Background(), "/v1/since?after=x&limit=1")
	if st != http.StatusBadRequest {
		t.Fatalf("status %d", st)
	}
	gone := NewClient(filepath.Join(t.TempDir(), "nothing.sock"))
	if _, err := gone.MaxID(context.Background()); err == nil {
		t.Fatal("no error without a tap")
	}
}

func TestOnlyIDsAndAIDsAreServed(t *testing.T) {
	ctx := context.Background()
	f := &fakeSrc{evs: []hubdb.Event{{ID: 1, AID: "a"}}}
	c := serve(t, f)
	b, st, err := c.get(ctx, "/v1/since?after=0&limit=10")
	if err != nil || st != 200 || string(b) != "[{\"id\":1,\"aid\":\"a\"}]\n" {
		t.Fatalf("%q %d %v", b, st, err)
	}
}
