package apns

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type fakeAPNs struct {
	srv   *httptest.Server
	mu    sync.Mutex
	reqs  []captured
	reply func(n int, r captured) (int, string)
}

type captured struct {
	Path  string
	Proto string
	H     http.Header
	Body  string
}

func newFake(t *testing.T) *fakeAPNs {
	t.Helper()
	f := &fakeAPNs{}
	f.srv = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b := make([]byte, 8192)
		n, _ := r.Body.Read(b)
		c := captured{Path: r.URL.Path, Proto: r.Proto, H: r.Header.Clone(), Body: string(b[:n])}
		f.mu.Lock()
		f.reqs = append(f.reqs, c)
		idx := len(f.reqs)
		f.mu.Unlock()
		status, body := 200, ""
		if f.reply != nil {
			status, body = f.reply(idx, c)
		}
		w.Header().Set("apns-id", "11111111-2222-3333-4444-555555555555")
		w.WriteHeader(status)
		w.Write([]byte(body))
	}))
	f.srv.EnableHTTP2 = true
	f.srv.StartTLS()
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeAPNs) caFile(t *testing.T) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "ca.pem")
	crt := f.srv.Certificate()
	if err := os.WriteFile(p, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: crt.Raw}), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func writeKey(t *testing.T) (string, *ecdsa.PrivateKey) {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	p := filepath.Join(t.TempDir(), "AuthKey_ABCDE12345.p8")
	if err := os.WriteFile(p, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600); err != nil {
		t.Fatal(err)
	}
	return p, k
}

func newClient(t *testing.T, f *fakeAPNs) (*Client, *ecdsa.PrivateKey) {
	t.Helper()
	p, k := writeKey(t)
	cfg := KeyConfig{File: p, KeyID: "ABCDE12345", TeamID: "TEAMID1234"}
	c, err := NewClient(map[string]KeyConfig{"sandbox": cfg, "production": cfg},
		map[string]string{"sandbox": f.srv.URL, "production": f.srv.URL}, f.caFile(t))
	if err != nil {
		t.Fatal(err)
	}
	return c, k
}

var tok64 = strings.Repeat("ab", 32)

func TestSendHeadersPayloadAndJWT(t *testing.T) {
	f := newFake(t)
	c, key := newClient(t, f)
	now := time.Unix(1_800_000_000, 0)
	c.Now = func() time.Time { return now }
	res := c.Send(context.Background(), Notification{Env: "sandbox", Token: tok64, PushType: TypeBackground,
		Topic: "chat.anet.hi", Priority: 5, CollapseID: "anet-wake", Expiration: now.Add(time.Hour), Payload: WakePayload()})
	if !res.OK() || res.ApnsID == "" {
		t.Fatalf("%+v", res)
	}
	r := f.reqs[0]
	if r.Proto != "HTTP/2.0" {
		t.Errorf("protocol %s, APNs needs HTTP/2", r.Proto)
	}
	if r.Path != "/3/device/"+tok64 {
		t.Errorf("path %s", r.Path)
	}
	for h, want := range map[string]string{"Apns-Push-Type": "background", "Apns-Topic": "chat.anet.hi", "Apns-Priority": "5",
		"Apns-Collapse-Id": "anet-wake", "Apns-Expiration": "1800003600"} {
		if got := r.H.Get(h); got != want {
			t.Errorf("%s = %q, want %q", h, got, want)
		}
	}
	if r.Body != `{"aps":{"content-available":1}}` {
		t.Errorf("wake payload %s", r.Body)
	}
	// the bearer token: ES256 over header.claims, r||s, kid and iss as configured
	parts := strings.Split(strings.TrimPrefix(r.H.Get("Authorization"), "bearer "), ".")
	if len(parts) != 3 {
		t.Fatalf("token %v", parts)
	}
	var hdr, cl map[string]any
	dec := func(s string, v any) {
		b, err := base64.RawURLEncoding.DecodeString(s)
		if err != nil || json.Unmarshal(b, v) != nil {
			t.Fatalf("decode %s: %v", s, err)
		}
	}
	dec(parts[0], &hdr)
	dec(parts[1], &cl)
	if hdr["alg"] != "ES256" || hdr["kid"] != "ABCDE12345" || cl["iss"] != "TEAMID1234" || cl["iat"] != float64(1_800_000_000) {
		t.Errorf("claims %v %v", hdr, cl)
	}
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	if len(sig) != 64 {
		t.Fatalf("signature is %d bytes; JWS ES256 is 64 (r||s), not ASN.1", len(sig))
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(&key.PublicKey, sum[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Error("signature does not verify")
	}
}

func TestProviderTokenIsReusedThenRefreshed(t *testing.T) {
	f := newFake(t)
	c, _ := newClient(t, f)
	now := time.Unix(1_800_000_000, 0)
	c.Now = func() time.Time { return now }
	send := func() string {
		c.Send(context.Background(), Notification{Env: "sandbox", Token: tok64, PushType: TypeBackground, Topic: "t", Priority: 5, Payload: WakePayload()})
		return f.reqs[len(f.reqs)-1].H.Get("Authorization")
	}
	a := send()
	now = now.Add(10 * time.Minute)
	if b := send(); b != a {
		t.Error("token minted again inside 20 minutes: APNs answers TooManyProviderTokenUpdates")
	}
	now = now.Add(35 * time.Minute)
	if c2 := send(); c2 == a {
		t.Error("token not renewed after 40 minutes; APNs refuses one older than 60")
	}
}

func TestExpiredProviderTokenRetriedOnce(t *testing.T) {
	f := newFake(t)
	f.reply = func(n int, _ captured) (int, string) {
		if n == 1 {
			return 403, `{"reason":"ExpiredProviderToken"}`
		}
		return 200, ""
	}
	c, _ := newClient(t, f)
	now := time.Unix(1_800_000_000, 0)
	c.Now = func() time.Time { return now.Add(time.Duration(len(f.reqs)) * 2 * time.Minute) }
	res := c.Send(context.Background(), Notification{Env: "sandbox", Token: tok64, PushType: TypeBackground, Topic: "t", Priority: 5, Payload: WakePayload()})
	if !res.OK() || len(f.reqs) != 2 {
		t.Fatalf("%+v after %d requests", res, len(f.reqs))
	}
	if f.reqs[0].H.Get("Authorization") == f.reqs[1].H.Get("Authorization") {
		t.Error("retried with the same expired token")
	}
}

func TestErrorClassification(t *testing.T) {
	cases := []struct {
		status        int
		body          string
		dead, retry   bool
		reason        string
		timestampWant int64
	}{
		{410, `{"reason":"Unregistered","timestamp":1700000000000}`, true, false, "Unregistered", 1700000000000},
		{400, `{"reason":"BadDeviceToken"}`, true, false, "BadDeviceToken", 0},
		{400, `{"reason":"DeviceTokenNotForTopic"}`, true, false, "DeviceTokenNotForTopic", 0},
		{400, `{"reason":"PayloadEmpty"}`, false, false, "PayloadEmpty", 0},
		{413, `{"reason":"PayloadTooLarge"}`, false, false, "PayloadTooLarge", 0},
		{429, `{"reason":"TooManyRequests"}`, false, true, "TooManyRequests", 0},
		{500, `{"reason":"InternalServerError"}`, false, true, "InternalServerError", 0},
		{503, `{"reason":"ServiceUnavailable"}`, false, true, "ServiceUnavailable", 0},
		{403, `{"reason":"InvalidProviderToken"}`, false, false, "InvalidProviderToken", 0},
	}
	for _, tc := range cases {
		f := newFake(t)
		f.reply = func(int, captured) (int, string) { return tc.status, tc.body }
		c, _ := newClient(t, f)
		res := c.Send(context.Background(), Notification{Env: "production", Token: tok64, PushType: TypeAlert, Topic: "t", Priority: 10, Payload: AlertPayload()})
		if res.OK() || res.Dead() != tc.dead || res.Retryable() != tc.retry || res.Reason != tc.reason || res.Timestamp != tc.timestampWant {
			t.Errorf("%d %s: %+v dead=%v retry=%v", tc.status, tc.reason, res, res.Dead(), res.Retryable())
		}
	}
}

func TestNetworkErrorIsRetryable(t *testing.T) {
	f := newFake(t)
	c, _ := newClient(t, f)
	f.srv.Close()
	res := c.Send(context.Background(), Notification{Env: "sandbox", Token: tok64, PushType: TypeBackground, Topic: "t", Priority: 5, Payload: WakePayload()})
	if res.Err == nil || !res.Retryable() || res.Dead() || res.OK() {
		t.Fatalf("%+v", res)
	}
	// the error must not carry the request's URL: its path is the device token
	if msg := res.Err.Error(); strings.Contains(msg, tok64) || strings.Contains(msg, "/3/device/") {
		t.Fatalf("the error names the token: %s", msg)
	}
}

func TestUnknownEnvironment(t *testing.T) {
	f := newFake(t)
	c, _ := newClient(t, f)
	if res := c.Send(context.Background(), Notification{Env: "staging", Token: tok64}); res.Err == nil {
		t.Fatal("sent to an unknown environment")
	}
}

func TestLoadKeyRefusals(t *testing.T) {
	dir := t.TempDir()
	write := func(name string, b []byte) string {
		p := filepath.Join(dir, name)
		os.WriteFile(p, b, 0o600)
		return p
	}
	if _, err := LoadKey(filepath.Join(dir, "missing.p8")); err == nil {
		t.Error("a missing file loaded")
	}
	if _, err := LoadKey(write("junk.p8", []byte("not pem"))); err == nil {
		t.Error("junk loaded")
	}
	k, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	if _, err := LoadKey(write("p384.p8", pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}))); err == nil {
		t.Error("a P-384 key loaded; APNs needs P-256")
	}
	p, _ := writeKey(t)
	if _, err := NewClient(map[string]KeyConfig{"sandbox": {File: p, KeyID: "short", TeamID: "TEAMID1234"}}, nil, ""); err == nil {
		t.Error("a short key id was accepted")
	}
}

func TestPayloads(t *testing.T) {
	var m map[string]map[string]any
	if err := json.Unmarshal(AlertPayload(), &m); err != nil {
		t.Fatal(err)
	}
	aps := m["aps"]
	if aps["mutable-content"] != float64(1) {
		t.Error("alert wake without mutable-content: the extension would not run")
	}
	alert := aps["alert"].(map[string]any)
	if alert["title-loc-key"] != AlertTitleKey || alert["loc-key"] != AlertBodyKey || len(alert) != 2 {
		t.Errorf("alert %v", alert)
	}
	if strings.Contains(string(AlertPayload()), "body\"") || len(aps) != 3 {
		t.Errorf("alert payload carries more than generic keys: %s", AlertPayload())
	}
	if string(WakePayload()) != `{"aps":{"content-available":1}}` {
		t.Error(string(WakePayload()))
	}
	want := `{"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},"content-available":1,"mutable-content":1,"thread-id":"anet"}}`
	if string(AlertWakePayload()) != want {
		t.Errorf("alert+wake payload %s", AlertWakePayload())
	}
}

func TestLiveActivityPayload(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	b, err := LiveActivityPayload(LiveActivity{Event: "update", ContentState: json.RawMessage(`{"phase":"waiting"}`), StaleIn: time.Minute}, now)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]map[string]any
	json.Unmarshal(b, &m)
	aps := m["aps"]
	if aps["event"] != "update" || aps["timestamp"] != float64(1_800_000_000) || aps["stale-date"] != float64(1_800_000_060) {
		t.Errorf("%s", b)
	}
	if aps["content-state"].(map[string]any)["phase"] != "waiting" {
		t.Errorf("%s", b)
	}
	if _, has := aps["alert"]; has {
		t.Error("an update without alert text carries one")
	}
	end, _ := LiveActivityPayload(LiveActivity{Event: "end", ContentState: json.RawMessage(`{}`), DismissIn: time.Hour}, now)
	if !strings.Contains(string(end), `"dismissal-date":1800003600`) {
		t.Errorf("%s", end)
	}
	if _, err := LiveActivityPayload(LiveActivity{Event: "start", ContentState: json.RawMessage(`{}`)}, now); err == nil {
		t.Error("start without attributes and alert accepted")
	}
	st, err := LiveActivityPayload(LiveActivity{Event: "start", ContentState: json.RawMessage(`{}`), AttributesType: "AgentActivityAttributes",
		Attributes: json.RawMessage(`{"mode":"run"}`), AlertTitle: "Run", AlertBody: "Continue on your phone", InputPushToken: true}, now)
	if err != nil || !strings.Contains(string(st), `"input-push-token":1`) || !strings.Contains(string(st), `"attributes-type":"AgentActivityAttributes"`) {
		t.Errorf("%s %v", st, err)
	}
	for _, bad := range []LiveActivity{
		{Event: "pause", ContentState: json.RawMessage(`{}`)},
		{Event: "update"},
		{Event: "update", ContentState: json.RawMessage(`[1]`)},
		{Event: "update", ContentState: json.RawMessage(`{"x":"` + strings.Repeat("a", 5000) + `"}`)},
	} {
		if _, err := LiveActivityPayload(bad, now); err == nil {
			t.Errorf("accepted %+v", bad.Event)
		}
	}
}

func TestRingPayload(t *testing.T) {
	sealed, collapse := strings.Repeat("A", 2086), strings.Repeat("B", 22)
	want := `{"anet":{"c":"` + collapse + `","s":"` + sealed + `","v":1},"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},"content-available":1,"interruption-level":"time-sensitive","mutable-content":1,"sound":"default","thread-id":"anet"}}`
	if got := string(RingPayload(sealed, collapse)); got != want {
		t.Fatalf("ring payload\n%s\nwant\n%s", got, want)
	}
	if n := len(RingPayload(sealed, collapse)); n > 4096 || n > 2400 {
		t.Fatalf("%d bytes", n)
	}
	// the other builders are untouched by the ring
	if string(WakePayload()) != `{"aps":{"content-available":1}}` || strings.Contains(string(AlertWakePayload()), "sound") {
		t.Fatal("a ring change reached the wake or alert payload")
	}
}
