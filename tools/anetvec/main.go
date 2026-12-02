// Command anetvec emits and checks cross-language conformance vectors for the Swift ANet node.
//
//	anetvec identity [-case N]          fixed-seed agent identity, witnessed by the suite hub
//	anetvec coredet                     CoreDet-CBOR accept and reject cases
//	anetvec relayauth                   PreimageV2 + signature cases (signer = suite agent)
//	anetvec pow [-bits 16] [-n 3]       regpow vectors with a tunable difficulty
//	anetvec dir  [-n 4]                 dirbox hash / prefix / box cases
//	anetvec session -epk HEX            hub side of L7 for a Swift one-time key
//	anetvec sealto -pub HEX -aid AID    Go sender seals a message to a Swift recipient key
//	anetvec openenv -sk HEX -aid AID -env HEX [-hubkel HEX]   Go receiver opens + verifies a Swift envelope
//	anetvec signbodies | verifydelegate | verifyresult   signed bodies both ways (cross-check.sh)
//	anetvec bodies                      golden bodies: DELEGATE-3, CHATMSG-3, RESULT-3, TASKDOC-3, VEC_STATUS_1 with negatives
//
// Every random input is SHA-256("anetvec/v1/<case>/<role>"), so output is reproducible, except
// where HPKE draws its ephemeral key (sealto): there the Swift side opens, it does not compare.
package main

import (
	"bytes"
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/hpke"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/ANetResearch/ANetCore/anetcid"
	"github.com/ANetResearch/ANetCore/coredet"
	"github.com/ANetResearch/ANetCore/delegation"
	"github.com/ANetResearch/ANetCore/dirbox"
	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/regpow"
	"github.com/ANetResearch/ANetCore/relayauth"
	"github.com/ANetResearch/ANetCore/seal"
)

func seedOf(c, role string) []byte {
	h := sha256.Sum256([]byte("anetvec/v1/" + c + "/" + role))
	return h[:]
}
func hx(b []byte) string { return hex.EncodeToString(b) }
func must[T any](v T, err error) T {
	if err != nil {
		fmt.Fprintln(os.Stderr, "anetvec:", err)
		os.Exit(1)
	}
	return v
}
func emit(v any) {
	e := json.NewEncoder(os.Stdout)
	e.SetIndent("", " ")
	e.SetEscapeHTML(false)
	must(0, e.Encode(v))
}
func unhex(s string) []byte { return must(hex.DecodeString(s)) }

// agent returns the case identity: icp by k0 = seed(case,k0), witness designation rot by
// k1 = seed(case,k1) naming the suite hub, next-key digest = SHA-256(pub(seed(case,k2))).
func agent(c string, rotTS uint64) (*identity.Controller, ed25519.PrivateKey) {
	k0 := ed25519.NewKeyFromSeed(seedOf(c, "k0"))
	k1 := ed25519.NewKeyFromSeed(seedOf(c, "k1"))
	k2 := ed25519.NewKeyFromSeed(seedOf(c, "k2"))
	nd := sha256.Sum256(k1.Public().(ed25519.PublicKey))
	icp := identity.KeyEvent{KELType: identity.KELType, Type: identity.Inception,
		Keys: [][]byte{k0.Public().(ed25519.PublicKey)}, NextDigest: nd[:], Threshold: 1,
		Timestamp: 1767225600000, Toad: identity.ToadField(identity.ToadAgent)}
	pre := must(coredet.Marshal(icp))
	aid := must(anetcid.Sum(pre))
	kel := must(identity.MarshalKEL([]identity.SignedEvent{{Event: icp, Sig: ed25519.Sign(k0, pre), EventID: aid}}))
	file := identity.IdentityFile{T: identity.IdentityFileType, KEL: kel, Cur: k0.Seed(), HotNext: k1.Seed(), State: identity.StateOK}
	ctl := must(identity.Restore(must(file.Marshal())))
	next := sha256.Sum256(k2.Public().(ed25519.PublicKey))
	ev := must(ctl.BuildWitnessDesignation(identity.SuiteController().AID(), next[:], rotTS))
	must(0, ctl.Adopt(ev))
	return ctl, k2
}

func cmdIdentity(args []string) {
	fs := flag.NewFlagSet("identity", flag.ExitOnError)
	c := fs.String("case", "id1", "case label")
	fs.Parse(args)
	ctl, k2 := agent(*c, 1767225660000)
	kel := ctl.KEL()
	var evs []map[string]any
	for _, se := range kel {
		pre := must(coredet.Marshal(se.Event))
		evs = append(evs, map[string]any{"seq": se.Event.Seq, "type": se.Event.Type, "preimage": hx(pre),
			"event_id": se.EventID, "sig": hx(se.Sig)})
	}
	hub := identity.SuiteController()
	emit(map[string]any{"case": *c, "aid": ctl.AID(), "hub_aid": hub.AID(), "events": evs,
		"kel": hx(must(identity.MarshalKEL(kel))), "hub_kel": hx(must(identity.MarshalKEL(hub.KEL()))),
		"seeds":         map[string]string{"k0": hx(seedOf(*c, "k0")), "k1": hx(seedOf(*c, "k1")), "k2_next": hx(k2.Seed())},
		"key_state_seq": ctl.CurrentSeq(), "next_digest": hx(kel[len(kel)-1].Event.NextDigest)})
}

type cdCase struct {
	Name string `json:"name"`
	Hex  string `json:"cbor"`
	Note string `json:"note,omitempty"`
}

func cmdCoreDet() {
	var ok []cdCase
	add := func(n string, v any) { ok = append(ok, cdCase{Name: n, Hex: hx(must(coredet.Marshal(v)))}) }
	for _, u := range []uint64{0, 23, 24, 255, 256, 65535, 65536, 1<<32 - 1, 1 << 32, 1<<53 + 1, 1<<64 - 1} {
		add(fmt.Sprintf("uint-%d", u), map[uint64]uint64{1: u})
	}
	for _, n := range []int{0, 23, 24, 255, 256, 65535, 65536} {
		add(fmt.Sprintf("bstr-len-%d", n), map[uint64][]byte{1: make([]byte, n)})
	}
	add("keys-sorted", map[uint64]string{64: "x", 30: "e", 24: "d", 23: "c", 20: "b", 1: "a", 255: "f", 256: "g", 65536: "h"})
	add("text-utf8", map[uint64]string{1: "中文   \U0001F600 é"})
	add("nested", map[uint64]any{1: []any{[]byte{1}, "a", uint64(7), true}, 2: map[uint64]any{3: false}})
	add("neg", map[uint64]int64{1: -1, 2: -24, 3: -25, 4: -256, 5: -257})
	bad := rejectCases()
	emit(map[string]any{"accept": ok, "reject": bad})
}

func rejectCases() []cdCase {
	return []cdCase{
		{"non-shortest-uint", "a101180a", "10 spelled with a 1-byte argument"},
		{"indefinite-map", "bf0101ff", "indefinite length"},
		{"unsorted-keys", "a202010101", "keys 2 then 1 (re-encode differs)"},
		{"duplicate-key", "a201010102", "key 1 twice"},
		{"tag", "a101c101", "tag 1 around 1"},
		{"null-value", "a101f6", "null where a typed value must stand (CORE-E4); an untyped any slot may hold null"},
		{"undefined-value", "a101f7", "undefined"},
		{"trailing-byte", "a1010100", "bytes after the item"},
		{"bad-utf8", "a10162c328", "invalid UTF-8 text"},
		{"indefinite-text", "a1017f6161ff", "chunked text"},
	}
}

func cmdRelayAuth() {
	ctl, _ := agent("ra", 1767225660000)
	hub := identity.SuiteController().AID()
	type c struct {
		action, method, target string
		body                   []byte
	}
	cases := []c{
		{relayauth.ActionPoll, "POST", "/relay/poll", []byte(`{"limit":100}`)},
		{relayauth.ActionAck, "POST", "/relay/ack", []byte(`{"items":[]}`)},
		{relayauth.ActionRegister, "POST", "/register", nil},
		{relayauth.ActionKeys, "POST", "/agents/" + ctl.AID() + "/keys", bytes.Repeat([]byte{0xff}, 70000)},
		{relayauth.ActionBalance, "GET", "/agents/" + ctl.AID() + "/balance?x=a%2Fb&y=中文", nil},
	}
	var out []map[string]any
	for i, k := range cases {
		ts := uint64(1767225700000 + i)
		pre := relayauth.PreimageV2(k.action, ctl.AID(), hub, ts, k.method, k.target, k.body)
		sig, seq := ctl.Sign(pre)
		out = append(out, map[string]any{"action": k.action, "aid": ctl.AID(), "hub_aid": hub, "ts": ts, "method": k.method,
			"target": k.target, "body_len": len(k.body), "body_sha256": hx(sha256Sum(k.body)), "preimage": string(pre),
			"seq": seq, "sig_b64": relayauth.EncodeSig(sig), "sig_hex": hx(sig)})
	}
	// escaping: a caller that breaks the "no slash" precondition
	out = append(out, map[string]any{"note": "escape", "preimage": string(relayauth.PreimageV2("po/ll", "a%b", "h/h", 1, "POST", "/", nil))})
	emit(map[string]any{"signer_seed_k1": hx(seedOf("ra", "k1")), "cases": out})
}
func sha256Sum(b []byte) []byte { h := sha256.Sum256(b); return h[:] }

func cmdPow(args []string) {
	fs := flag.NewFlagSet("pow", flag.ExitOnError)
	bits := fs.Int("bits", 16, "difficulty")
	n := fs.Int("n", 3, "cases")
	fs.Parse(args)
	hub, aid := identity.SuiteController().AID(), must(agentAID("pw"))
	var out []map[string]any
	for i := 0; i < *n; i++ {
		var seed [32]byte
		copy(seed[:], seedOf("pow", fmt.Sprint("seed", i)))
		for c := uint64(0); ; c++ {
			nonce := make([]byte, 8)
			for j := 0; j < 8; j++ {
				nonce[7-j] = byte(c >> (8 * j))
			}
			if regpow.Check(hub, aid, seed, nonce, *bits) {
				h := must(regpow.Hash(hub, aid, seed, nonce))
				out = append(out, map[string]any{"hub_aid": hub, "aid": aid, "seed": hx(seed[:]), "bits": *bits,
					"counter": c, "nonce": hx(nonce), "hash": hx(h[:])})
				break
			}
		}
	}
	emit(map[string]any{"rule": "smallest counter c (u64be nonce) with >= bits leading zero bits", "cases": out})
}
func agentAID(c string) (string, error) { ctl, _ := agent(c, 1767225660000); return ctl.AID(), nil }

func cmdDir(args []string) {
	var out []map[string]any
	for i := 0; i < 4; i++ {
		ctl, _ := agent(fmt.Sprint("dir", i), 1767225660000)
		h := must(dirbox.Hash(ctl.AID()))
		var pfx []map[string]any
		for _, b := range []int{0, 1, 7, 8, 9, 10} {
			pfx = append(pfx, map[string]any{"bits": b, "prefix": hx(must(dirbox.Prefix(h, b)))})
		}
		e := &dirbox.DirEntry{AID: ctl.AID(), Home: identity.SuiteController().AID(), KEL: must(identity.MarshalKEL(ctl.KEL())), Keys: []byte{1}}
		box := must(dirbox.Seal(ctl.AID(), e, bytes.NewReader(seedOf("dir", fmt.Sprint("nonce", i)))))
		out = append(out, map[string]any{"aid": ctl.AID(), "h": hx(h), "key": hx(must(dirbox.Key(ctl.AID()))), "prefixes": pfx, "box": hx(box)})
	}
	emit(map[string]any{"cases": out})
}

func cmdSession(args []string) {
	fs := flag.NewFlagSet("session", flag.ExitOnError)
	epk := fs.String("epk", "", "hex X25519 one-time public key")
	fs.Parse(args)
	hub := identity.SuiteController().AID()
	sid, k := seedOf("sess", "sid")[:16], seedOf("sess", "k")
	enc, ct, err := relayauth.SealSessionKey(unhex(*epk), hub, sid, k)
	must(0, err)
	body := []byte("envelope bytes")
	mac := must(relayauth.SessionMAC(k, sid, 1767225700000, "POST", "/relay/send", "", body))
	emit(map[string]any{"hub_aid": hub, "sid": hx(sid), "enc": hx(enc), "ct": hx(ct), "k_sess": hx(k),
		"mac_case": map[string]any{"ts": 1767225700000, "method": "POST", "target": "/relay/send", "home": "", "body": hx(body), "mac": hx(mac)}})
}

// chatBody is an anet.message/1 text ChatMsg (wire keys 1 kind, 2 body, 9 msg_id).
func chatBody(text string) []byte {
	return must((&delegation.ChatMsg{Kind: delegation.ChatText, Body: text, MsgID: "m-" + hx(seedOf("chat", text)[:4])}).Marshal())
}

func cmdSealTo(args []string) {
	fs := flag.NewFlagSet("sealto", flag.ExitOnError)
	pub := fs.String("pub", "", "hex recipient X25519 epoch public key")
	aid := fs.String("aid", "", "recipient AID")
	now := fs.Uint64("now", uint64(time.Now().UnixMilli()), "unix ms")
	fs.Parse(args)
	ctl, _ := agent("sealto", *now-60000) // rot ts must be <= now
	hub := identity.SuiteController()
	tip := ctl.KEL()[len(ctl.KEL())-1]
	notice := must(identity.SignNotice(hub, identity.NoticeBody{AID: ctl.AID(), Seq: tip.Event.Seq, Head: tip.EventID, ObservedAt: *now}))
	day := uint64(86400000)
	nb := *now / day * day
	kp := must(seal.DeriveKeyPair(seal.SuiteX25519, seedOf("sealto", "senderEnc"), nb, nb+day))
	set := &seal.EncKeySet{Type: seal.EncKeySetType, AID: ctl.AID(), Seq: *now, IssuedAt: *now, Keys: []seal.EncKey{kp.Public}}
	set.Mbox = seal.Mbox{Epoch: 1, Pub: ed25519.NewKeyFromSeed(seedOf("sealto", "mbox")).Public().(ed25519.PublicKey)}
	signed := must(seal.SignEncKeySet(set, ctl.Sign))
	recip := seal.NewEncKey(seal.SuiteX25519, unhex(*pub), nb, nb+day)
	inner := &seal.SealedInner{From: ctl.AID(), KeyStateSeq: ctl.CurrentSeq(), To: *aid, Type: seal.TypeMessage,
		IX: "ix-" + hx(seedOf("sealto", "ix")[:6]), MID: seedOf("sealto", "mid")[:16], TS: *now, Exp: *now + 3600000,
		Body: chatBody("你好 hello"), KEL: must(identity.MarshalKEL(ctl.KEL())), Notices: [][]byte{notice},
		Keys: must(signed.Marshal())}
	env, ack, err := seal.Seal(inner, &recip, ctl.Sign, seal.SealOpts{})
	must(0, err)
	env = must(seal.SetAccess(env, &seal.Access{Kind: seal.AccessKindSession}))
	emit(map[string]any{"envelope": hx(env), "ack_key": hx(ack[:]), "sender_aid": ctl.AID(), "sender_kel": hx(inner.KEL),
		"hub_aid": hub.AID(), "hub_kel": hx(must(identity.MarshalKEL(hub.KEL()))), "kid": hx(recip.KID),
		"expect": map[string]any{"type": inner.Type, "ix": inner.IX, "mid": hx(inner.MID), "ts": inner.TS, "exp": inner.Exp,
			"body": hx(inner.Body), "handle": hx(func() []byte { h := ack.Handle(); return h[:] }())}})
}

func cmdOpenEnv(args []string) {
	fs := flag.NewFlagSet("openenv", flag.ExitOnError)
	sk := fs.String("sk", "", "hex X25519 epoch private key")
	aid := fs.String("aid", "", "recipient AID")
	envHex := fs.String("env", "", "hex envelope")
	nb := fs.Uint64("nb", 0, "key not_before")
	na := fs.Uint64("na", 0, "key not_after")
	now := fs.Uint64("now", uint64(time.Now().UnixMilli()), "unix ms")
	hubKEL := fs.String("hubkel", "", "hex hub KEL (default: the suite hub)")
	fs.Parse(args)
	res := map[string]any{}
	fail := func(step string, err error) {
		res["failed_at"], res["error"] = step, err.Error()
		emit(res)
		os.Exit(2)
	}
	// Rebuild the key pair from the private scalar bytes (suite 1: 32-byte X25519 scalar).
	kp := must(seal.DeriveKeyPair(seal.SuiteX25519, make([]byte, 32), *nb, *na)) // placeholder, replaced below
	kp.Private = unhex(*sk)
	kp.Public = seal.NewEncKey(seal.SuiteX25519, pubOf(kp.Private), *nb, *na)
	op, err := seal.Open(unhex(*envHex), *aid, seal.StaticKeyRing{kp}, nil)
	if err != nil {
		fail("open", err)
	}
	if err := seal.CheckTime(&op.Inner, *now); err != nil {
		fail("time", err)
	}
	hubKELs := func(string) ([]identity.SignedEvent, bool) { return identity.SuiteController().KEL(), true }
	if *hubKEL != "" {
		hk := must(identity.UnmarshalKEL(unhex(*hubKEL)))
		hubKELs = func(string) ([]identity.SignedEvent, bool) { return hk, true }
	}
	if err := seal.CheckNotice(&op.Inner, op.KEL, hubKELs, *now); err != nil {
		fail("notice", err)
	}
	if err := seal.VerifyInnerSig(&op.Inner, op.Preimage, op.KEL, *now); err != nil {
		fail("sig", err)
	}
	res["ok"], res["from"], res["type"], res["ix"], res["body"], res["layers"] = true, op.Inner.From, op.Inner.Type, op.Inner.IX, hx(op.Inner.Body), op.Layers
	emit(res)
}

func cmdPadme(args []string) {
	fs := flag.NewFlagSet("padme", flag.ExitOnError)
	n := fs.Int("n", 70000, "table 1..n")
	fs.Parse(args)
	vals := make([]string, 0, *n)
	for i := 1; i <= *n; i++ {
		vals = append(vals, fmt.Sprint(seal.Padme(i)))
	}
	big := []int{1 << 20, 1<<20 + 1, 123456789, 1<<31 - 1, 1 << 31, 1<<40 + 12345}
	var bigOut []map[string]int
	for _, b := range big {
		bigOut = append(bigOut, map[string]int{"n": b, "padme": seal.Padme(b)})
	}
	emit(map[string]any{"rule": "values[i-1] = Padme(i) for i in 1..n; padme(0) = 0", "n": *n, "values_csv": strings.Join(vals, ","), "big": bigOut})
}

// cmdHPKE emits Go crypto/hpke derive-key-pair outputs (RFC 9180 DeriveKeyPair, X25519) for fixed IKMs, so the hand-rolled
// Swift provider is compared with Go's implementation and not only with the RFC vector.
func cmdHPKE(args []string) {
	var out []map[string]any
	for i := 0; i < 6; i++ {
		ikm := seedOf("hpke", fmt.Sprint("ikm", i))
		if i == 0 {
			ikm = nil // 32 zero bytes: the degenerate input
			ikm = make([]byte, 32)
		}
		sk := must(hpke.DHKEM(ecdh.X25519()).DeriveKeyPair(ikm))
		skb := must(sk.Bytes())
		out = append(out, map[string]any{"ikm": hx(ikm), "sk": hx(skb), "pk": hx(sk.PublicKey().Bytes())})
	}
	emit(map[string]any{"about": "crypto/hpke DHKEM(X25519) DeriveKeyPair", "cases": out})
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: anetvec identity|coredet|relayauth|pow|dir|session|sealto|openenv [flags]")
		os.Exit(64)
	}
	a := os.Args[2:]
	switch os.Args[1] {
	case "identity":
		cmdIdentity(a)
	case "coredet":
		cmdCoreDet()
	case "relayauth":
		cmdRelayAuth()
	case "pow":
		cmdPow(a)
	case "dir":
		cmdDir(a)
	case "session":
		cmdSession(a)
	case "sealto":
		cmdSealTo(a)
	case "openenv":
		cmdOpenEnv(a)
	case "hpke":
		cmdHPKE(a)
	case "signbodies":
		cmdSignBodies(a)
	case "verifydelegate":
		cmdVerifyDelegate(a)
	case "verifyresult":
		cmdVerifyResult(a)
	case "bodies":
		cmdBodies()
	case "padme":
		cmdPadme(a)
	default:
		fmt.Fprintln(os.Stderr, "unknown subcommand", os.Args[1])
		os.Exit(64)
	}
}
