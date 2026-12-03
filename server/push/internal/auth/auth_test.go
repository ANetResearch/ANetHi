package auth

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/identity/identitytest"
	"github.com/ANetResearch/ANetCore/relayauth"
)

type fakeKELs struct {
	mu    sync.Mutex
	kels  map[string][]byte
	reg   map[string]bool
	calls int
	err   error
}

func (f *fakeKELs) KEL(_ context.Context, aid string) ([]byte, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls++
	if f.err != nil {
		return nil, false, f.err
	}
	return f.kels[aid], f.reg[aid], nil
}

func (f *fakeKELs) set(c *identity.Controller, registered bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	raw, err := identity.MarshalKEL(c.KEL())
	if err != nil {
		panic(err)
	}
	if f.kels == nil {
		f.kels, f.reg = map[string][]byte{}, map[string]bool{}
	}
	f.kels[c.AID()], f.reg[c.AID()] = raw, registered
}

const svc = "hub.example/push"

type rig struct {
	v   *Verifier
	k   *fakeKELs
	now time.Time
	c   *identity.Controller
}

func newRig(t *testing.T) *rig {
	t.Helper()
	c, err := identitytest.Agent()
	if err != nil {
		t.Fatal(err)
	}
	r := &rig{k: &fakeKELs{}, now: time.UnixMilli(1_800_000_000_000), c: c}
	r.k.set(c, true)
	r.v = &Verifier{Service: svc, KELs: r.k, Now: func() time.Time { return r.now }}
	r.now = r.now.Add(time.Second) // the verifier's start (its floor) is before the first request
	return r
}

func (r *rig) req(t *testing.T, action string, ts uint64, body string) *http.Request {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/push/v1/register", bytes.NewReader([]byte(body)))
	SignRequest(req, r.c, action, svc, ts, []byte(body))
	return req
}

func (r *rig) ts() uint64 { return uint64(r.now.UnixMilli()) }

func wantErr(t *testing.T, e *Error, status int, reason string) {
	t.Helper()
	if e == nil {
		t.Fatalf("accepted; want %d %s", status, reason)
	}
	if e.Status != status || e.Reason != reason {
		t.Fatalf("got %d %s (%s); want %d %s", e.Status, e.Reason, e.Detail, status, reason)
	}
}

func TestPreimageShape(t *testing.T) {
	got := string(Preimage("push-register", "baid", "h/push", 42, "POST", "/push/v1/register", []byte("x")))
	// sha256("POST\0/push/v1/register\0x") in unpadded base64url
	want := "anet-push/v1/push-register/baid/h%2Fpush/42/" + digestOf("POST", "/push/v1/register", "x")
	if got != want {
		t.Fatalf("preimage\n got %s\nwant %s", got, want)
	}
}

// The same vector is in docs/design/harness/18-push-and-continuation.md for the Swift side;
// it was computed with an independent implementation (python hashlib).
func TestPreimageGolden(t *testing.T) {
	got := string(Preimage(ActionRegister, "bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq",
		"hub.agentnetwork.org.cn/push", 1796292000123, "POST", "/push/v1/register",
		[]byte(`{"aid":"bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq","apns_token":"00","env":"sandbox"}`)))
	const want = "anet-push/v1/push-register/bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq/hub.agentnetwork.org.cn%2Fpush/1796292000123/w_Bnkeu-FqNnhUOI1TGHpwNJNDEaT0E5s1acIowY78M"
	if got != want {
		t.Fatalf("\n got %s\nwant %s", got, want)
	}
}

func TestVerifyAccepts(t *testing.T) {
	r := newRig(t)
	aid, body, e := r.v.Verify(context.Background(), r.req(t, ActionRegister, r.ts(), `{"a":1}`), ActionRegister)
	if e != nil {
		t.Fatal(e)
	}
	if aid != r.c.AID() || string(body) != `{"a":1}` {
		t.Fatalf("aid %s body %s", aid, body)
	}
}

func TestVerifyRejects(t *testing.T) {
	ctx := context.Background()
	t.Run("missing headers", func(t *testing.T) {
		r := newRig(t)
		req := httptest.NewRequest(http.MethodPost, "/x", nil)
		_, _, e := r.v.Verify(ctx, req, ActionRegister)
		wantErr(t, e, 401, "auth_headers")
	})
	t.Run("repeated header", func(t *testing.T) {
		r := newRig(t)
		req := r.req(t, ActionRegister, r.ts(), "{}")
		req.Header.Add(relayauth.HeaderAID, r.c.AID())
		_, _, e := r.v.Verify(ctx, req, ActionRegister)
		wantErr(t, e, 401, "auth_headers")
	})
	t.Run("not an aid", func(t *testing.T) {
		r := newRig(t)
		req := r.req(t, ActionRegister, r.ts(), "{}")
		req.Header.Set(relayauth.HeaderAID, "nope")
		_, _, e := r.v.Verify(ctx, req, ActionRegister)
		wantErr(t, e, 401, "bad_aid")
	})
	t.Run("non canonical ts", func(t *testing.T) {
		r := newRig(t)
		req := r.req(t, ActionRegister, r.ts(), "{}")
		req.Header.Set(relayauth.HeaderTS, "0"+strconv.FormatUint(r.ts(), 10))
		_, _, e := r.v.Verify(ctx, req, ActionRegister)
		wantErr(t, e, 401, "bad_ts")
	})
	t.Run("clock skew", func(t *testing.T) {
		r := newRig(t)
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts()-6*60_000, "{}"), ActionRegister)
		wantErr(t, e, 401, "ts_outside_window")
		_, _, e = r.v.Verify(ctx, r.req(t, ActionRegister, r.ts()+6*60_000, "{}"), ActionRegister)
		wantErr(t, e, 401, "ts_outside_window")
	})
	t.Run("signed before the relay started", func(t *testing.T) {
		r := newRig(t)
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts()-30_000, "{}"), ActionRegister)
		wantErr(t, e, 401, "ts_stale")
	})
	t.Run("body changed", func(t *testing.T) {
		r := newRig(t)
		req := r.req(t, ActionRegister, r.ts(), `{"a":1}`)
		req.Body = http.NoBody
		req2 := httptest.NewRequest(http.MethodPost, "/push/v1/register", bytes.NewReader([]byte(`{"a":2}`)))
		req2.Header = req.Header
		_, _, e := r.v.Verify(ctx, req2, ActionRegister)
		wantErr(t, e, 401, "bad_signature")
	})
	t.Run("path changed", func(t *testing.T) {
		r := newRig(t)
		req := r.req(t, ActionRegister, r.ts(), "{}")
		req.URL.Path = "/push/v1/unregister"
		_, _, e := r.v.Verify(ctx, req, ActionRegister)
		wantErr(t, e, 401, "bad_signature")
	})
	t.Run("other action", func(t *testing.T) {
		r := newRig(t)
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionUnregister)
		wantErr(t, e, 401, "bad_signature")
	})
	t.Run("other audience", func(t *testing.T) {
		r := newRig(t)
		r.v.Service = "elsewhere/push"
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister)
		wantErr(t, e, 401, "bad_signature")
	})
	t.Run("hub signature domain is not accepted", func(t *testing.T) {
		r := newRig(t)
		req := r.req(t, ActionRegister, r.ts(), "{}")
		// a relayauth v2 signature over the same fields, as a hub request would carry it
		pre := relayauth.PreimageV2(ActionRegister, r.c.AID(), svc, r.ts(), req.Method, req.URL.EscapedPath(), []byte("{}"))
		sig, _ := r.c.Sign(pre)
		req.Header.Set(relayauth.HeaderSig, relayauth.EncodeSig(sig))
		_, _, e := r.v.Verify(ctx, req, ActionRegister)
		wantErr(t, e, 401, "bad_signature")
	})
	t.Run("unknown aid", func(t *testing.T) {
		r := newRig(t)
		other, _ := identitytest.Agent()
		other2, _ := identity.InceptAgent(7) // a different AID the hub does not hold
		_ = other
		r.c = other2
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister)
		wantErr(t, e, 401, "unknown_aid")
	})
	t.Run("departed aid", func(t *testing.T) {
		r := newRig(t)
		r.k.set(r.c, false)
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister)
		wantErr(t, e, 401, "not_registered")
	})
	t.Run("hub down", func(t *testing.T) {
		r := newRig(t)
		r.k.err = context.DeadlineExceeded
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister)
		wantErr(t, e, 503, "hub_unavailable")
	})
	t.Run("body over the limit", func(t *testing.T) {
		r := newRig(t)
		r.v.MaxBody = 8
		_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "0123456789abcdef"), ActionRegister)
		wantErr(t, e, 413, "body_too_large")
	})
}

func TestReplay(t *testing.T) {
	r := newRig(t)
	ctx := context.Background()
	ts := r.ts()
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, ts, "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	// the same signed request again, byte for byte
	_, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, ts, "{}"), ActionRegister)
	wantErr(t, e, 401, "replayed")
	// a later time is a new request; an earlier one inside the window still goes (out of order)
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, ts+10, "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, ts+5, "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	// once a time 30 s ahead was accepted, one more than 30 s behind it is stale
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, ts+60_000, "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	_, _, e = r.v.Verify(ctx, r.req(t, ActionRegister, ts+20, "{}"), ActionRegister)
	wantErr(t, e, 401, "ts_stale")
}

func TestForgedRequestsDoNotBurnTimes(t *testing.T) {
	r := newRig(t)
	ctx := context.Background()
	ts := r.ts()
	forged := r.req(t, ActionRegister, ts, "{}")
	forged.Header.Set(relayauth.HeaderSig, relayauth.EncodeSig(make([]byte, 64)))
	_, _, e := r.v.Verify(ctx, forged, ActionRegister)
	wantErr(t, e, 401, "bad_signature")
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, ts, "{}"), ActionRegister); e != nil {
		t.Fatalf("the genuine request at the same time was refused: %v", e)
	}
}

func TestRotationIsPickedUp(t *testing.T) {
	r := newRig(t)
	ctx := context.Background()
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	// The AID rotates; the hub knows the new KEL, this relay still caches the old one.
	if err := identitytest.Rotate(r.c, 5000); err != nil {
		t.Fatal(err)
	}
	r.k.set(r.c, true)
	r.now = r.now.Add(10 * time.Second) // older than RefreshAfter, younger than KELTTL
	before := r.k.calls
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister); e != nil {
		t.Fatalf("a request under the new key was refused: %v", e)
	}
	if r.k.calls != before+1 {
		t.Fatalf("expected one refetch, got %d", r.k.calls-before)
	}
}

func TestOldKeyStateIsRefused(t *testing.T) {
	r := newRig(t)
	ctx := context.Background()
	old := r.req(t, ActionRegister, r.ts()+1, "{}") // signed at seq 0
	if err := identitytest.Rotate(r.c, 5000); err != nil {
		t.Fatal(err)
	}
	r.k.set(r.c, true)
	r.now = r.now.Add(10 * time.Second)
	_, _, e := r.v.Verify(ctx, old, ActionRegister)
	wantErr(t, e, 401, "bad_signature")
}

func TestKELCache(t *testing.T) {
	r := newRig(t)
	ctx := context.Background()
	for i := 0; i < 3; i++ {
		if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts()+uint64(i), "{}"), ActionRegister); e != nil {
			t.Fatal(e)
		}
	}
	if r.k.calls != 1 {
		t.Fatalf("KEL fetched %d times for 3 requests", r.k.calls)
	}
	r.now = r.now.Add(KELTTL + time.Second)
	if _, _, e := r.v.Verify(ctx, r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	if r.k.calls != 2 {
		t.Fatalf("KEL not refetched after the TTL: %d calls", r.k.calls)
	}
}

func TestSweep(t *testing.T) {
	r := newRig(t)
	if _, _, e := r.v.Verify(context.Background(), r.req(t, ActionRegister, r.ts(), "{}"), ActionRegister); e != nil {
		t.Fatal(e)
	}
	r.now = r.now.Add(11 * time.Minute)
	r.v.Sweep()
	if len(r.v.signers) != 0 {
		t.Fatal("stale signer kept")
	}
}

func TestHubKELs(t *testing.T) {
	c, _ := identitytest.Agent()
	raw, _ := identity.MarshalKEL(c.KEL())
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/agents/" + c.AID() + "/kel":
			w.Write([]byte(`{"aid":"` + c.AID() + `","kel":"` + b64(raw) + `","registered":true}`))
		case "/agents/bother/kel":
			w.Write([]byte(`{"aid":"bother","kel":"","registered":true}`))
		case "/agents/b500/kel":
			http.Error(w, "x", 500)
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	h := &HubKELs{BaseURL: srv.URL}
	got, reg, err := h.KEL(context.Background(), c.AID())
	if err != nil || !reg || !bytes.Equal(got, raw) {
		t.Fatalf("got %v %v %v", len(got), reg, err)
	}
	if got, _, err := h.KEL(context.Background(), "bmissing"); got != nil || err != nil {
		t.Fatalf("404 must be (nil, nil), got %v %v", got, err)
	}
	if _, _, err := h.KEL(context.Background(), "b500"); err == nil {
		t.Fatal("a 500 must be an error")
	}
}
