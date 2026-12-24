package e2e

// The phone's side of the feature ring, as the end-to-end driver needs it: the keys derived from
// a ring secret, the collapse value, opening a sealed ring body and the ring tag. It is checked
// against the Inbox's contract vectors (contract/vectors/ring.json of ANet Inbox 0.4.1, copied to
// internal/server/testdata/ring-vectors.json) by TestRingCryptoMatchesTheContractVectors, which
// runs with the unit tests; the end-to-end test (ring_test.go, tag e2e) uses the same code on the
// pushes the relay sends.

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"testing"
)

const (
	ringLabel       = "anet-ring/1"
	ringSealedBytes = 1564
	ringPlainBytes  = 1536
)

var b64 = base64.RawURLEncoding.Strict()

type ringKeys struct {
	seal, col, token [32]byte
}

func deriveRing(secret []byte) ringKeys {
	d := func(info string) (k [32]byte) {
		b, err := hkdf.Key(sha256.New, secret, nil, info, 32)
		if err != nil {
			panic(err)
		}
		copy(k[:], b)
		return k
	}
	return ringKeys{seal: d("anet-ring/1 seal"), col: d("anet-ring/1 collapse"), token: d("anet-ring/1 token")}
}

func (k ringKeys) tokenText() string { return b64.EncodeToString(k.token[:]) }

func (k ringKeys) tokenHash() string {
	h := sha256.Sum256(k.token[:])
	return hex.EncodeToString(h[:])
}

func (k ringKeys) collapse(group string) string {
	m := hmac.New(sha256.New, k.col[:])
	m.Write([]byte(group))
	return b64.EncodeToString(m.Sum(nil)[:16])
}

func ringTag(secret []byte, url string) string {
	h := sha256.New()
	h.Write(secret)
	h.Write([]byte(url))
	return hex.EncodeToString(h.Sum(nil)[:4])
}

// open opens the sealed text (base64url) of a ring push with the collapse value it came with.
func (k ringKeys) open(collapse, sealedText string) ([]byte, error) {
	sealed, err := b64.DecodeString(sealedText)
	if err != nil {
		return nil, err
	}
	if len(sealed) != ringSealedBytes {
		return nil, errors.New("a sealed ring body is 1564 bytes")
	}
	blk, err := aes.NewCipher(k.seal[:])
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(blk)
	if err != nil {
		return nil, err
	}
	aad := append([]byte(ringLabel+"\x00"), collapse...)
	plain, err := gcm.Open(nil, sealed[:12], sealed[12:], aad)
	if err != nil {
		return nil, err
	}
	if len(plain) != ringPlainBytes {
		return nil, errors.New("the padded body is not 1536 bytes")
	}
	return bytes.TrimRight(plain, " "), nil
}

// ringBody is a ring body as the phone reads it (design 3.4).
type ringBody struct {
	V       int    `json:"v"`
	ID      string `json:"id"`
	Kind    string `json:"kind"`
	Ref     string `json:"ref"`
	Task    string `json:"task"`
	At      int64  `json:"at"`
	Sent    int64  `json:"sent"`
	Title   string `json:"title"`
	Body    string `json:"body"`
	Agent   string `json:"agent"`
	Urgency int    `json:"urgency"`
	Ask     *struct {
		Type    string `json:"type"`
		Form    string `json:"form"`
		Risk    int    `json:"risk"`
		Deny    int    `json:"deny"`
		Free    int    `json:"free"`
		Expires int64  `json:"expires"`
		Clipped bool   `json:"clipped"`
	} `json:"ask"`
	Close *struct {
		Reason string `json:"reason"`
		By     string `json:"by"`
	} `json:"close"`
}

// group is what a ring's collapse value is computed over: the request for ask and close, the
// message otherwise.
func (b ringBody) group() string {
	if b.Kind == "ask" || b.Kind == "close" {
		return b.Ref
	}
	return b.ID
}

type ringVectorFile struct {
	Secrets []struct {
		Name        string `json:"name"`
		Key         string `json:"key"`
		URL         string `json:"url"`
		SealKey     string `json:"seal_key"`
		CollapseKey string `json:"collapse_key"`
		Token       string `json:"token"`
		TokenHash   string `json:"token_hash"`
		Tag         string `json:"tag"`
	} `json:"secrets"`
	Seals []struct {
		Name     string `json:"name"`
		Secret   string `json:"secret"`
		Group    string `json:"group"`
		Collapse string `json:"collapse"`
		Body     string `json:"body"`
		Sealed   string `json:"sealed"`
	} `json:"seals"`
	Fails []struct {
		Name     string `json:"name"`
		Secret   string `json:"secret"`
		Collapse string `json:"collapse"`
		Sealed   string `json:"sealed"`
	} `json:"fails"`
}

func TestRingCryptoMatchesTheContractVectors(t *testing.T) {
	raw, err := os.ReadFile("../internal/server/testdata/ring-vectors.json")
	if err != nil {
		t.Fatal(err)
	}
	var v ringVectorFile
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatal(err)
	}
	keys := map[string]ringKeys{}
	for _, s := range v.Secrets {
		secret, err := b64.DecodeString(s.Key)
		if err != nil || len(secret) != 32 {
			t.Fatalf("%s: key %v", s.Name, err)
		}
		k := deriveRing(secret)
		keys[s.Name] = k
		if hex.EncodeToString(k.seal[:]) != s.SealKey || hex.EncodeToString(k.col[:]) != s.CollapseKey ||
			k.tokenText() != s.Token || k.tokenHash() != s.TokenHash || ringTag(secret, s.URL) != s.Tag {
			t.Errorf("%s: derived values differ from the vectors", s.Name)
		}
	}
	if len(v.Seals) == 0 || len(v.Fails) == 0 {
		t.Fatal("no vectors")
	}
	for _, s := range v.Seals {
		k := keys[s.Secret]
		if got := k.collapse(s.Group); got != s.Collapse {
			t.Errorf("%s: collapse %s, want %s", s.Name, got, s.Collapse)
		}
		body, err := k.open(s.Collapse, s.Sealed)
		if err != nil || string(body) != s.Body {
			t.Errorf("%s: open %v %q", s.Name, err, body)
		}
	}
	for _, f := range v.Fails {
		if _, err := keys[f.Secret].open(f.Collapse, f.Sealed); err == nil {
			t.Errorf("%s: opened", f.Name)
		}
	}
}
