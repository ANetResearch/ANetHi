//go:build e2e

// End to end: a real anet-hub and two real anet nodes (scripts/anet-rig.sh), the real anet-push
// binary reading the hub's hub.db, and a fake APNs. Node B is the "phone": it registers with the
// relay, goes to sleep (its daemon is stopped, so its mailbox fills), node A sends it a task, and
// the fake APNs must receive a wake push with no content.
//
// Run through server/push/scripts/e2e.sh, which starts the rig and builds the binary.
package e2e

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetHi/server/push/internal/auth"
)

const service = "e2e.test/push"

var (
	rigDir = os.Getenv("ANET_RIG_DIR")
	script = os.Getenv("ANET_RIG_SCRIPT")
	binary = os.Getenv("ANET_PUSH_BIN")
	hubURL = os.Getenv("ANET_RIG_HUB_URL")
)

type apnsHit struct {
	Path string
	H    http.Header
	Body string
	At   time.Time
}

type fakeAPNs struct {
	mu   sync.Mutex
	hits []apnsHit
	srv  *httptest.Server
}

func (f *fakeAPNs) snapshot() []apnsHit {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]apnsHit(nil), f.hits...)
}

func startAPNs(t *testing.T) *fakeAPNs {
	f := &fakeAPNs{}
	f.srv = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		f.mu.Lock()
		f.hits = append(f.hits, apnsHit{r.URL.Path, r.Header.Clone(), string(b), time.Now()})
		f.mu.Unlock()
		w.Header().Set("apns-id", "e2e")
		w.WriteHeader(200)
	}))
	f.srv.EnableHTTP2 = true
	f.srv.StartTLS()
	t.Cleanup(f.srv.Close)
	return f
}

func rig(t *testing.T, args ...string) string {
	t.Helper()
	cmd := exec.Command("bash", append([]string{script}, args...)...)
	cmd.Env = os.Environ()
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("anet-rig.sh %v: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}

func loadNode(t *testing.T, n string) *identity.Controller {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(rigDir, "node-"+n, "identity.kel"))
	if err != nil {
		t.Fatal(err)
	}
	c, err := identity.Restore(b)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func freePort(t *testing.T) string {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return l.Addr().String()
}

type safeBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *safeBuf) Write(p []byte) (int, error) { s.mu.Lock(); defer s.mu.Unlock(); return s.b.Write(p) }
func (s *safeBuf) String() string              { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

func TestWakeReachesAPNsWithoutContent(t *testing.T) {
	if rigDir == "" || script == "" || binary == "" || hubURL == "" {
		t.Skip("run through server/push/scripts/e2e.sh")
	}
	phone, other := loadNode(t, "b"), loadNode(t, "a")
	if got := rig(t, "aid", "b"); got != phone.AID() {
		t.Fatalf("identity file holds %s, the rig says %s", phone.AID(), got)
	}
	fake := startAPNs(t)
	dir := t.TempDir()
	caPath := filepath.Join(dir, "ca.pem")
	os.WriteFile(caPath, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: fake.srv.Certificate().Raw}), 0o600)
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	keyPath := filepath.Join(dir, "AuthKey_E2EKEY1234.p8")
	os.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)

	addr := freePort(t)
	logs := &safeBuf{}
	cmd := exec.Command(binary, "serve",
		"-listen", addr, "-data-dir", filepath.Join(dir, "data"), "-hub-url", hubURL,
		"-hub-db", filepath.Join(rigDir, "hub-data", "hub.db"), "-service", service,
		"-apns-key-file", keyPath, "-apns-key-id", "E2EKEY1234", "-apns-team-id", "E2ETEAM123",
		"-apns-sandbox-host", fake.srv.URL, "-apns-production-host", fake.srv.URL, "-apns-ca-file", caPath,
		"-wake-interval", "2s", "-alert-interval", "2s", "-watch-interval", "100ms")
	cmd.Stdout, cmd.Stderr = logs, logs
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		cmd.Process.Kill()
		cmd.Wait()
		if t.Failed() {
			t.Logf("anet-push log:\n%s", logs.String())
		}
	})
	base := "http://" + addr
	waitUntil(t, 10*time.Second, "anet-push healthy", func() bool {
		r, err := http.Get(base + "/push/healthz")
		if err != nil {
			return false
		}
		defer r.Body.Close()
		return r.StatusCode == 200
	})

	post := func(c *identity.Controller, action, path string, body any) (int, string) {
		raw, _ := json.Marshal(body)
		req, _ := http.NewRequest(http.MethodPost, base+path, bytes.NewReader(raw))
		auth.SignRequest(req, c, action, service, uint64(time.Now().UnixMilli()), raw)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, string(b)
	}
	token := strings.Repeat("5e", 32)

	// 1. An AID the hub knows can register; a signature by another AID cannot register it.
	if code, out := post(other, auth.ActionRegister, "/push/v1/register",
		map[string]any{"aid": phone.AID(), "apns_token": token, "env": "sandbox"}); code != 400 {
		t.Fatalf("node A registered node B's AID: %d %s", code, out)
	}
	if code, out := post(phone, auth.ActionRegister, "/push/v1/register",
		map[string]any{"aid": phone.AID(), "apns_token": token, "env": "sandbox", "topics": []string{"wake"}}); code != 200 {
		t.Fatalf("register: %d %s", code, out)
	}

	// 2. The phone sleeps: its daemon stops, so mail stays in the hub mailbox. Node A sends.
	rig(t, "stop-node", "b")
	t.Cleanup(func() { exec.Command("bash", script, "start-node", "b").Run() })
	secret := "e2e-secret-" + fmt.Sprint(time.Now().UnixNano())
	rig(t, "send", "a", phone.AID(), secret)

	// 3. The fake APNs receives a wake.
	waitUntil(t, 15*time.Second, "a wake push at the fake APNs", func() bool { return len(fake.snapshot()) >= 1 })
	hit := fake.snapshot()[0]
	if hit.Path != "/3/device/"+token {
		t.Errorf("path %s", hit.Path)
	}
	for h, want := range map[string]string{"Apns-Push-Type": "background", "Apns-Priority": "5", "Apns-Topic": "chat.anet.hi", "Apns-Collapse-Id": "anet-wake"} {
		if got := hit.H.Get(h); got != want {
			t.Errorf("%s = %q, want %q", h, got, want)
		}
	}
	if !strings.HasPrefix(hit.H.Get("Authorization"), "bearer ey") {
		t.Errorf("no provider token: %q", hit.H.Get("Authorization"))
	}
	if hit.Body != `{"aps":{"content-available":1}}` {
		t.Errorf("wake payload %q", hit.Body)
	}
	for _, leak := range []string{phone.AID(), other.AID(), secret, token} {
		if strings.Contains(hit.Body, leak) || strings.Contains(fmt.Sprint(hit.H), leak) {
			t.Errorf("the push carries %.10s...", leak)
		}
	}

	// 4. A burst is coalesced: three more messages inside the 2 s interval make one trailing wake.
	n0 := len(fake.snapshot())
	for i := 0; i < 3; i++ {
		rig(t, "send", "a", phone.AID(), fmt.Sprintf("burst %d", i))
	}
	time.Sleep(5 * time.Second)
	if got := len(fake.snapshot()) - n0; got < 1 || got > 2 {
		t.Errorf("a burst of 3 messages produced %d pushes, want 1 or 2", got)
	}

	// 5. Switch to alert wakes: generic text only, mutable-content.
	if code, out := post(phone, auth.ActionRegister, "/push/v1/register",
		map[string]any{"aid": phone.AID(), "apns_token": token, "env": "sandbox", "topics": []string{"alert"}}); code != 200 {
		t.Fatalf("re-register: %d %s", code, out)
	}
	time.Sleep(2500 * time.Millisecond)
	n1 := len(fake.snapshot())
	rig(t, "send", "a", phone.AID(), secret+"-alert")
	waitUntil(t, 15*time.Second, "an alert push", func() bool { return len(fake.snapshot()) > n1 })
	al := fake.snapshot()[n1]
	if al.H.Get("Apns-Push-Type") != "alert" || !strings.Contains(al.Body, `"mutable-content":1`) || strings.Contains(al.Body, secret) {
		t.Errorf("alert push: %v %s", al.H, al.Body)
	}

	// 6. Unregister: no more pushes.
	if code, out := post(phone, auth.ActionUnregister, "/push/v1/unregister", map[string]any{"aid": phone.AID()}); code != 200 {
		t.Fatalf("unregister: %d %s", code, out)
	}
	time.Sleep(2500 * time.Millisecond)
	n2 := len(fake.snapshot())
	rig(t, "send", "a", phone.AID(), "after unregister")
	time.Sleep(4 * time.Second)
	if got := len(fake.snapshot()); got != n2 {
		t.Errorf("%d pushes after unregistering", got-n2)
	}

	// 7. The relay's log names neither AIDs nor tokens.
	out := logs.String()
	for _, leak := range []string{phone.AID(), other.AID(), token, secret} {
		if strings.Contains(out, leak) {
			t.Errorf("the log contains %.10s...", leak)
		}
	}
	for i, h := range fake.snapshot() {
		t.Logf("apns hit %d: %s type=%s prio=%s collapse=%s body=%s", i, h.Path[:20]+"...", h.H.Get("Apns-Push-Type"),
			h.H.Get("Apns-Priority"), h.H.Get("Apns-Collapse-Id"), h.Body)
	}
	t.Logf("anet-push log:\n%s", out)
}

func waitUntil(t *testing.T, d time.Duration, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(d)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}
