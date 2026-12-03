package auth

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/ANetResearch/ANetCore/relayauth"
)

// TestSwiftSignedRequests verifies, with the production Verifier, requests signed by the iOS
// app's own code (ANetWire PushAuth, Packages/ANetKit). The file is written by
// `PUSH_GOLDEN_WRITE=1 swift test --filter PushAuthTests` on the Mac; CryptoKit signatures are
// randomised, so it is a snapshot of what the Swift side produces, not a reproducible vector.
// If either side changes the preimage, this test or its Swift twin fails.
func TestSwiftSignedRequests(t *testing.T) {
	raw, err := os.ReadFile("testdata/swift-requests.json")
	if err != nil {
		t.Skipf("no Swift-signed requests yet: %v", err)
	}
	var f struct {
		Service string `json:"service"`
		Cases   []struct {
			Name   string `json:"name"`
			AID    string `json:"aid"`
			KEL    string `json:"kel"`
			Seq    uint64 `json:"seq"`
			Action string `json:"action"`
			Method string `json:"method"`
			Target string `json:"target"`
			Body   string `json:"body"`
			TS     uint64 `json:"ts"`
			Sig    string `json:"sig"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	if len(f.Cases) < 8 {
		t.Fatalf("expected 8 cases, got %d", len(f.Cases))
	}
	kels := &swiftKELs{kels: map[string][]byte{}}
	for _, c := range f.Cases {
		b, err := base64.RawURLEncoding.DecodeString(c.KEL)
		if err != nil {
			t.Fatal(err)
		}
		kels.kels[c.AID] = b
	}
	for _, c := range f.Cases {
		t.Run(c.Name, func(t *testing.T) {
			now := time.UnixMilli(int64(c.TS))
			v := &Verifier{Service: f.Service, KELs: kels, Now: func() time.Time { return now }}
			now = time.UnixMilli(int64(c.TS) - 2000) // the verifier "starts" before the request is signed
			v.Start()
			now = time.UnixMilli(int64(c.TS) + 50)
			req := httptest.NewRequest(c.Method, c.Target, bytes.NewReader([]byte(c.Body)))
			req.Header.Set(relayauth.HeaderAID, c.AID)
			req.Header.Set(relayauth.HeaderTS, strconv.FormatUint(c.TS, 10))
			req.Header.Set(relayauth.HeaderSeq, strconv.FormatUint(c.Seq, 10))
			req.Header.Set(relayauth.HeaderSig, c.Sig)
			aid, body, e := v.Verify(context.Background(), req, c.Action)
			if e != nil {
				t.Fatalf("Swift-signed %s refused: %v", c.Name, e)
			}
			if aid != c.AID || string(body) != c.Body {
				t.Fatalf("verified aid/body differ: %s %q", aid, body)
			}
			// the same bytes under another action, another service or a changed body must not verify
			for what, mut := range map[string]func(*http.Request) (string, string){
				"action":  func(r *http.Request) (string, string) { return otherAction(c.Action), f.Service },
				"service": func(r *http.Request) (string, string) { return c.Action, "other.example/push" },
			} {
				a, s := mut(req)
				v2 := &Verifier{Service: s, KELs: kels, Now: func() time.Time { return now }}
				r2 := httptest.NewRequest(c.Method, c.Target, bytes.NewReader([]byte(c.Body)))
				r2.Header = req.Header.Clone()
				if _, _, e := v2.Verify(context.Background(), r2, a); e == nil || e.Reason != "bad_signature" {
					t.Fatalf("%s change: want bad_signature, got %v", what, e)
				}
			}
			v3 := &Verifier{Service: f.Service, KELs: kels, Now: func() time.Time { return now }}
			r3 := httptest.NewRequest(c.Method, c.Target, bytes.NewReader([]byte(c.Body+" ")))
			r3.Header = req.Header.Clone()
			if _, _, e := v3.Verify(context.Background(), r3, c.Action); e == nil || e.Reason != "bad_signature" {
				t.Fatalf("body change: want bad_signature, got %v", e)
			}
		})
	}
}

func otherAction(a string) string {
	if a == ActionRegister {
		return ActionUnregister
	}
	return ActionRegister
}

type swiftKELs struct {
	mu   sync.Mutex
	kels map[string][]byte
}

func (s *swiftKELs) KEL(_ context.Context, aid string) ([]byte, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.kels[aid], true, nil
}
