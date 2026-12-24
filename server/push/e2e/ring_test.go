//go:build e2e

// The ring tier end to end, without a real phone (design push-live 7.4): a real local hub and
// real anet nodes (scripts/anet-rig.sh, plus node C from scripts/e2e-ring.sh), ANet Inbox 0.4.1
// ($ANET_INBOX_BIN) on node A, the real anet-push 0.3.0 with a fake APNs, and this driver acting
// as two phones. Phone B declares the feature ring; phone C is the same kind of phone without it
// and is the reference for what ANet Inbox 0.4.0 sends. Each phone's node serves message.send/1
// from a Unix socket of this test, so that every wake call is captured with its bytes.
//
// The relay is reached as https://push.e2e.test/push/v1/ring: the Inbox runs with HTTPS_PROXY set
// to a CONNECT proxy of this test and SSL_CERT_FILE set to a test CA, and the proxy leads every
// tunnel to a TLS front with a certificate for that name, which forwards the calls to the relay
// in place (0.3.0, 0.2, or none while it is stopped).
//
// The captured ring pushes and the ring secret are written to $RING_E2E_OUT/ring-e2e.json for
// `swift test --filter RingE2E` (ANetNotifyTests). Run through server/push/scripts/e2e-ring.sh.
package e2e

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetHi/server/push/internal/auth"
)

const (
	ringHost   = "push.e2e.test"
	ringURL    = "https://" + ringHost + "/push/v1/ring"
	wakeEveryS = 30 // phone_wake_every_s of the test policy (the least the policy takes)
	awayAfterS = 30 // away_after_s of the test policy
	agentName  = "E2E Agent"
)

// phoneFeatures are the features ANet Hi declares (HiCore InboxWire.phoneFeatures); phone B adds
// ring.
var phoneFeatures = []string{"ask", "result", "status", "task", "question", "multi", "pull", "session", "transcript", "resume",
	"live", "presence", "subtasks", "start"}

func (p *phone) features() []string {
	if p.ring {
		return append(slices.Clone(phoneFeatures), "ring")
	}
	return slices.Clone(phoneFeatures)
}

var (
	inboxBin   = os.Getenv("ANET_INBOX_BIN")
	relay02Bin = os.Getenv("ANET_PUSH_02_BIN")
	ringOut    = os.Getenv("RING_E2E_OUT")
)

// ------------------------------------------------------------- TLS front and CONNECT proxy

// testCA makes a CA and a server certificate for ringHost signed by it.
func testCA(t *testing.T) (caPEM []byte, leaf tls.Certificate) {
	t.Helper()
	caKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "ANet ring e2e CA"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(24 * time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign}
	caDER, err := x509.CreateCertificate(rand.Reader, ca, ca, &caKey.PublicKey, caKey)
	if err != nil {
		t.Fatal(err)
	}
	caCert, _ := x509.ParseCertificate(caDER)
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	leafT := &x509.Certificate{SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: ringHost}, DNSNames: []string{ringHost},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(24 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, leafT, caCert, &k.PublicKey, caKey)
	if err != nil {
		t.Fatal(err)
	}
	return pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: caDER}), tls.Certificate{Certificate: [][]byte{der}, PrivateKey: k}
}

// frontCall is one ring call as the front saw it, with the answer it passed back.
type frontCall struct {
	At     time.Time
	Status int
	Reason string
	UA     string
	Body   string
}

// ringFront is the relay's public side: TLS for ringHost, every request forwarded to the relay
// that is in place (backend), 502 while none answers.
type ringFront struct {
	srv     *httptest.Server
	backend atomic.Value // string: the relay's base URL
	mu      sync.Mutex
	calls   []frontCall
}

func startFront(t *testing.T, leaf tls.Certificate) *ringFront {
	f := &ringFront{}
	f.backend.Store("")
	hc := &http.Client{Timeout: 20 * time.Second}
	f.srv = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(io.LimitReader(r.Body, 16<<10))
		fc := frontCall{At: time.Now(), UA: r.Header.Get("User-Agent"), Body: string(body)}
		defer func() {
			if r.URL.Path == "/push/v1/ring" {
				f.mu.Lock()
				f.calls = append(f.calls, fc)
				f.mu.Unlock()
			}
		}()
		base, _ := f.backend.Load().(string)
		req, _ := http.NewRequestWithContext(r.Context(), r.Method, base+r.URL.RequestURI(), bytes.NewReader(body))
		for _, h := range []string{"Content-Type", "Accept", "User-Agent"} {
			req.Header.Set(h, r.Header.Get(h))
		}
		var resp *http.Response
		var err error
		if base != "" {
			resp, err = hc.Do(req)
		}
		if base == "" || err != nil {
			fc.Status = http.StatusBadGateway
			http.Error(w, "bad gateway", http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		out, _ := io.ReadAll(resp.Body)
		var reply struct {
			Reason string `json:"reason"`
		}
		json.Unmarshal(out, &reply)
		fc.Status, fc.Reason = resp.StatusCode, reply.Reason
		for _, h := range []string{"Content-Type", "Retry-After"} {
			if v := resp.Header.Get(h); v != "" {
				w.Header().Set(h, v)
			}
		}
		w.WriteHeader(resp.StatusCode)
		w.Write(out)
	}))
	f.srv.TLS = &tls.Config{Certificates: []tls.Certificate{leaf}, MinVersion: tls.VersionTLS12}
	f.srv.EnableHTTP2 = true
	f.srv.StartTLS()
	t.Cleanup(f.srv.Close)
	return f
}

func (f *ringFront) snapshot() []frontCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]frontCall(nil), f.calls...)
}

// connectProxy is the Inbox's HTTPS_PROXY: it accepts CONNECT and leads every tunnel to the
// front, whatever host was asked for (the hosts are recorded).
type connectProxy struct {
	ln    net.Listener
	mu    sync.Mutex
	hosts []string
}

func startProxy(t *testing.T, target string) *connectProxy {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	p := &connectProxy{ln: ln}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go p.serve(c, target)
		}
	}()
	t.Cleanup(func() { ln.Close() })
	return p
}

func (p *connectProxy) serve(c net.Conn, target string) {
	defer c.Close()
	br := bufio.NewReader(c)
	req, err := http.ReadRequest(br)
	if err != nil {
		return
	}
	if req.Method != http.MethodConnect {
		io.WriteString(c, "HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\n\r\n")
		return
	}
	p.mu.Lock()
	p.hosts = append(p.hosts, req.Host)
	p.mu.Unlock()
	up, err := net.DialTimeout("tcp", target, 5*time.Second)
	if err != nil {
		io.WriteString(c, "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n")
		return
	}
	defer up.Close()
	io.WriteString(c, "HTTP/1.1 200 Connection established\r\n\r\n")
	done := make(chan struct{})
	go func() { io.Copy(up, br); up.(*net.TCPConn).CloseWrite(); close(done) }()
	io.Copy(c, up)
	<-done
}

func (p *connectProxy) snapshot() []string {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]string(nil), p.hosts...)
}

// ------------------------------------------------------------- anet nodes

// anetNode is a node of the rig, driven through its own control and A2A interfaces.
type anetNode struct {
	name, home string
	orig       []byte // config.json as the test found it
}

func rigNode(t *testing.T, name string) *anetNode {
	t.Helper()
	n := &anetNode{name: name, home: filepath.Join(rigDir, "node-"+name)}
	b, err := os.ReadFile(filepath.Join(n.home, "config.json"))
	if err != nil {
		t.Fatalf("node %s: %v (scripts/e2e-ring.sh prepares nodes a, b and c)", name, err)
	}
	n.orig = b
	return n
}

func (n *anetNode) read(t *testing.T, rel string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(n.home, rel))
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(b))
}

func (n *anetNode) control(t *testing.T, path string, body any) (map[string]any, error) {
	t.Helper()
	var cfg struct {
		ControlAddr string `json:"control_addr"`
	}
	json.Unmarshal([]byte(n.read(t, "config.json")), &cfg)
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequest(http.MethodPost, "http://"+cfg.ControlAddr+path, bytes.NewReader(raw))
	req.Header.Set("Authorization", "Bearer "+n.read(t, "control_token.txt"))
	req.Header.Set("Content-Type", "application/json")
	resp, err := (&http.Client{Timeout: 10 * time.Second}).Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	out := map[string]any{}
	json.NewDecoder(resp.Body).Decode(&out)
	if resp.StatusCode != 200 {
		return out, fmt.Errorf("node %s %s: %d %v", n.name, path, resp.StatusCode, out)
	}
	return out, nil
}

func (n *anetNode) aid(t *testing.T) string {
	t.Helper()
	st, err := n.control(t, "/status", map[string]any{})
	if err != nil {
		t.Fatal(err)
	}
	aid, _ := st["aid"].(string)
	if aid == "" {
		t.Fatalf("node %s reports no AID", n.name)
	}
	return aid
}

func (n *anetNode) anet(args ...string) ([]byte, error) {
	cmd := exec.Command(filepath.Join(rigDir, "bin", "anet"), args...)
	cmd.Env = append(os.Environ(), "ANET_HOME="+n.home)
	return cmd.CombinedOutput()
}

// restart stops and starts the node's daemon (its own pid file) and waits for its control
// interface.
func (n *anetNode) restart(t *testing.T) {
	t.Helper()
	n.anet("stop")
	if out, err := n.anet("up"); err != nil {
		t.Fatalf("anet up (node %s): %v %s", n.name, err, out)
	}
	waitUntil(t, 30*time.Second, "node "+n.name+" control", func() bool {
		_, err := n.control(t, "/status", map[string]any{})
		return err == nil
	})
}

// serve declares message.send/1 or the Inbox's capabilities in modules.service of the node's
// config.json (the rest is kept), as the Inbox's own installer would; restart applies it.
func (n *anetNode) serve(t *testing.T, entries []map[string]any) {
	t.Helper()
	path := filepath.Join(n.home, "config.json")
	dec := json.NewDecoder(bytes.NewReader(n.orig))
	dec.UseNumber()
	var cfg map[string]any
	if err := dec.Decode(&cfg); err != nil {
		t.Fatal(err)
	}
	modules, _ := cfg["modules"].(map[string]any)
	if modules == nil {
		modules = map[string]any{}
	}
	service, _ := modules["service"].(map[string]any)
	if service == nil {
		service = map[string]any{}
	}
	service["capabilities"] = entries
	modules["service"] = service
	cfg["modules"] = modules
	b, _ := json.MarshalIndent(cfg, "", "  ")
	if err := os.WriteFile(path, append(b, '\n'), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		os.WriteFile(path, n.orig, 0o600)
		n.anet("stop")
		n.anet("up")
	})
}

// publish adds a public capability entry (POST /inbound/policy takes the whole list).
func (n *anetNode) publish(t *testing.T, entry map[string]any) {
	t.Helper()
	cur, err := n.control(t, "/inbound/policy", map[string]any{})
	if err != nil {
		t.Fatal(err)
	}
	list := []any{}
	if l, ok := cur["public_capabilities"].([]any); ok {
		for _, e := range l {
			if m, _ := e.(map[string]any); m["id"] != entry["id"] {
				list = append(list, e)
			}
		}
	}
	list = append(list, entry)
	if _, err := n.control(t, "/inbound/policy", map[string]any{"public_capabilities": list}); err != nil {
		t.Fatal(err)
	}
}

func (n *anetNode) rpc(t *testing.T, to string, body any) (json.RawMessage, error) {
	addr, tok := n.read(t, "modules/a2a/a2a_addr.txt"), n.read(t, "modules/a2a/a2a_token.txt")
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequest(http.MethodPost, "http://"+addr+"/a2a/v1/agents/"+to+"/jsonrpc", bytes.NewReader(raw))
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Content-Type", "application/json")
	resp, err := (&http.Client{Timeout: 30 * time.Second}).Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	out, _ := io.ReadAll(resp.Body)
	var env struct {
		Result json.RawMessage `json:"result"`
		Error  *struct {
			Code    int    `json:"code"`
			Message string `json:"message"`
		} `json:"error"`
	}
	if resp.StatusCode != 200 || json.Unmarshal(out, &env) != nil {
		return nil, fmt.Errorf("a2a %d: %s", resp.StatusCode, out)
	}
	if env.Error != nil {
		return nil, fmt.Errorf("a2a error %d: %s", env.Error.Code, env.Error.Message)
	}
	return env.Result, nil
}

// a2aTask is the part of an A2A task the driver reads.
type a2aTask struct {
	ID     string `json:"id"`
	Status struct {
		State   string `json:"state"`
		Message struct {
			Parts []struct {
				Text string `json:"text"`
			} `json:"parts"`
		} `json:"message"`
	} `json:"status"`
	Artifacts []struct {
		Parts []struct {
			Data map[string]any `json:"data"`
		} `json:"parts"`
	} `json:"artifacts"`
	Metadata map[string]any `json:"metadata"`
}

func parseTask(res json.RawMessage) (a2aTask, error) {
	var wrap struct {
		Task json.RawMessage `json:"task"`
	}
	json.Unmarshal(res, &wrap)
	raw := wrap.Task
	if len(raw) == 0 {
		raw = res
	}
	var tk a2aTask
	if err := json.Unmarshal(raw, &tk); err != nil || tk.ID == "" {
		return tk, fmt.Errorf("a2a: answer without a task: %s", res)
	}
	tk.Status.State = strings.ReplaceAll(strings.ToLower(strings.TrimPrefix(tk.Status.State, "TASK_STATE_")), "_", "-")
	return tk, nil
}

func (tk a2aTask) terminal() bool {
	switch tk.Status.State {
	case "completed", "failed", "rejected", "canceled", "cancelled":
		return true
	}
	return false
}

// observed is the provider's JSON answer of a completed capability call.
func (tk a2aTask) observed() json.RawMessage {
	for _, a := range tk.Artifacts {
		for _, p := range a.Parts {
			if p.Data == nil {
				continue
			}
			if ev, ok := p.Data["evidence"].(map[string]any); ok {
				if s, ok := ev["observed_state"].(string); ok && json.Valid([]byte(s)) {
					return json.RawMessage(s)
				}
				continue
			}
			b, _ := json.Marshal(p.Data)
			return b
		}
	}
	return nil
}

func (tk a2aTask) reason() string {
	if r, _ := tk.Metadata["anet.reason"].(string); r != "" {
		return r
	}
	for _, p := range tk.Status.Message.Parts {
		if p.Text != "" {
			return p.Text
		}
	}
	return tk.Status.State
}

// call makes a capability call from this node to the node to and waits for its answer.
func (n *anetNode) call(t *testing.T, to, capability string, args any) (json.RawMessage, error) {
	t.Helper()
	body := map[string]any{"jsonrpc": "2.0", "id": 1, "method": "SendMessage", "params": map[string]any{
		"message": map[string]any{"role": "ROLE_USER", "messageId": "e2e-" + randHex(8),
			"parts": []any{map[string]any{"data": map[string]any{"skill": capability, "args": args}}}},
		"configuration": map[string]any{"historyLength": 0, "returnImmediately": true},
	}}
	res, err := n.rpc(t, to, body)
	if err != nil {
		return nil, err
	}
	tk, err := parseTask(res)
	deadline := time.Now().Add(30 * time.Second)
	for err == nil && !tk.terminal() {
		if time.Now().After(deadline) {
			return nil, fmt.Errorf("%s: no answer in 30 s", capability)
		}
		time.Sleep(250 * time.Millisecond)
		res, err = n.rpc(t, to, map[string]any{"jsonrpc": "2.0", "id": 2, "method": "GetTask", "params": map[string]any{"id": tk.ID, "historyLength": 0}})
		if err == nil {
			tk, err = parseTask(res)
		}
	}
	if err != nil {
		return nil, err
	}
	if tk.Status.State != "completed" {
		return nil, fmt.Errorf("%s %s: %s", capability, tk.Status.State, tk.reason())
	}
	return tk.observed(), nil
}

func randHex(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// ------------------------------------------------------------- phones

// phoneCall is one message.send/1 call that the Inbox made to a phone's node.
type phoneCall struct {
	Caller string
	Args   string
	At     time.Time
}

// phone is a simulated phone: its node, its message.send/1 socket and, for B, its ring secret.
type phone struct {
	name   string
	node   *anetNode
	ctrl   *identity.Controller
	aid    string
	token  string // its APNs device token at the relay
	ring   bool
	secret []byte
	keys   ringKeys
	seq    int64
	cursor int64

	mu    sync.Mutex
	calls []phoneCall
}

func newPhone(t *testing.T, name string, ring bool) *phone {
	t.Helper()
	p := &phone{name: name, node: rigNode(t, name), ctrl: loadNode(t, name), token: randHex(32), ring: ring}
	p.aid = p.ctrl.AID()
	if ring {
		p.secret = make([]byte, 32)
		rand.Read(p.secret)
		p.keys = deriveRing(p.secret)
	}
	// Short socket paths: a Unix socket path holds at most 107 bytes.
	dir, err := os.MkdirTemp("", "ring-e2e-"+name)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	sock, tokFile, tok := filepath.Join(dir, "msg.sock"), filepath.Join(dir, "msg.token"), randHex(32)
	os.WriteFile(tokFile, []byte(tok+"\n"), 0o600)
	ln, err := net.Listen("unix", sock)
	if err != nil {
		t.Fatal(err)
	}
	srv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+tok {
			http.Error(w, `{"error":"unauthorized"}`, http.StatusUnauthorized)
			return
		}
		raw, _ := io.ReadAll(io.LimitReader(r.Body, 1<<20))
		args := raw
		var probe map[string]json.RawMessage
		if json.Unmarshal(raw, &probe) == nil {
			_, hasID := probe["id"]
			_, hasKind := probe["kind"]
			if a, ok := probe["args"]; ok && !hasID && !hasKind {
				args = a
			}
		}
		p.mu.Lock()
		p.calls = append(p.calls, phoneCall{Caller: r.Header.Get("X-ANet-Caller"), Args: string(args), At: time.Now()})
		p.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, `{"ok":true}`)
	})}
	go srv.Serve(ln)
	t.Cleanup(func() { srv.Close() })
	p.node.serve(t, []map[string]any{{"id": "message.send/1", "url": "unix://" + sock + ":/v1/cap/message.send/1",
		"description": "ANet ring e2e: phone " + name, "token_file": tokFile, "timeout_ms": json.Number("30000")}})
	return p
}

func (p *phone) wakes() []phoneCall {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]phoneCall(nil), p.calls...)
}

func (p *phone) query(t *testing.T, inboxAID string, q map[string]any) (map[string]json.RawMessage, error) {
	raw, err := p.node.call(t, inboxAID, "inbox.query/1", q)
	if err != nil {
		return nil, err
	}
	out := map[string]json.RawMessage{}
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil, fmt.Errorf("inbox.query/1 %v: %s", q["op"], raw)
	}
	return out, nil
}

type ringReport struct {
	State string `json:"state"`
	Tag   string `json:"tag"`
}

// hello declares the phone's features, and for B a ring declaration with a new seq.
func (p *phone) hello(t *testing.T, inboxAID string) *ringReport {
	t.Helper()
	q := map[string]any{"op": "hello", "contract": "1.3", "features": p.features(), "name": "E2E phone " + strings.ToUpper(p.name)}
	if p.ring {
		p.seq = max(p.seq+1, time.Now().UnixMilli())
		q["ring"] = map[string]any{"key": b64.EncodeToString(p.secret), "url": ringURL, "seq": p.seq}
	}
	out, err := p.query(t, inboxAID, q)
	if err != nil {
		t.Fatalf("hello %s: %v", p.name, err)
	}
	return reportOf(out["ring"])
}

// reportOf reads a ring report member; nil when it is absent.
func reportOf(raw json.RawMessage) *ringReport {
	if len(raw) == 0 || string(raw) == "null" {
		return nil
	}
	var r ringReport
	json.Unmarshal(raw, &r)
	return &r
}

// syncAll fetches everything queued for the phone and acknowledges it with the last cursor.
func (p *phone) syncAll(t *testing.T, inboxAID string) ([]json.RawMessage, *ringReport) {
	t.Helper()
	var msgs []json.RawMessage
	var rep *ringReport
	for range 20 {
		out, err := p.query(t, inboxAID, map[string]any{"op": "sync", "since": p.cursor})
		if err != nil {
			t.Fatalf("sync %s: %v", p.name, err)
		}
		var page []json.RawMessage
		var more bool
		json.Unmarshal(out["messages"], &page)
		json.Unmarshal(out["cursor"], &p.cursor)
		json.Unmarshal(out["more"], &more)
		msgs = append(msgs, page...)
		rep = reportOf(out["ring"])
		if !more && len(page) == 0 {
			break
		}
	}
	return msgs, rep
}

func (p *phone) wantArmed(t *testing.T, what string, r *ringReport) {
	t.Helper()
	if tag := ringTag(p.secret, ringURL); r == nil || r.State != "armed" || r.Tag != tag {
		t.Errorf("%s: ring report %+v, want armed with tag %s", what, r, tag)
	}
}

// ------------------------------------------------------------- the Inbox

type inboxProc struct {
	dir  string
	cmd  *exec.Cmd
	logs *safeBuf
	hc   *http.Client
	aid  string
}

func startInbox(t *testing.T, nodeA *anetNode, proxyAddr, caPath string) *inboxProc {
	t.Helper()
	dir, err := os.MkdirTemp("", "ring-e2e-inbox")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	run := filepath.Join(dir, "run")
	os.MkdirAll(run, 0o700)
	os.WriteFile(filepath.Join(run, "svc.token"), []byte(randHex(32)+"\n"), 0o600)
	cfg, _ := json.Marshal(map[string]any{"name": "E2E Inbox", "lang": "en", "anet_data_dir": nodeA.home, "agent": agentName})
	os.WriteFile(filepath.Join(dir, "config.json"), cfg, 0o600)
	sock, tokFile := filepath.Join(run, "svc.sock"), filepath.Join(run, "svc.token")
	var entries []map[string]any
	for _, id := range []string{"message.send/1", "inbox.pair/1", "inbox.query/1"} {
		entries = append(entries, map[string]any{"id": id, "url": "unix://" + sock + ":/v1/cap/" + id, "description": "ANet Inbox (ring e2e)",
			"token_file": tokFile, "timeout_ms": json.Number("30000")})
	}
	nodeA.serve(t, entries)
	nodeA.restart(t)
	nodeA.publish(t, map[string]any{"id": "message.send/1", "allow_only": true, "per_caller_per_min": 60, "per_caller_inflight": 4,
		"max_args_bytes": 16384, "discard": true})

	ib := &inboxProc{dir: dir, logs: &safeBuf{}}
	env := []string{}
	for _, kv := range os.Environ() {
		k, _, _ := strings.Cut(kv, "=")
		switch strings.ToUpper(k) {
		case "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY", "SSL_CERT_FILE", "SSL_CERT_DIR", "ANET_INBOX_DIR", "ANET_DATA_DIR", "ANET_HOME":
			continue
		}
		env = append(env, kv)
	}
	env = append(env, "ANET_INBOX_DIR="+dir, "ANET_DATA_DIR="+nodeA.home, "HTTPS_PROXY=http://"+proxyAddr, "SSL_CERT_FILE="+caPath)
	ib.cmd = exec.Command(inboxBin, "serve")
	ib.cmd.Env = env
	ib.cmd.Stdout, ib.cmd.Stderr = ib.logs, ib.logs
	if err := ib.cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		ib.cmd.Process.Signal(os.Interrupt)
		done := make(chan struct{})
		go func() { ib.cmd.Wait(); close(done) }()
		select {
		case <-done:
		case <-time.After(10 * time.Second):
			ib.cmd.Process.Kill()
			<-done
		}
		if t.Failed() {
			t.Logf("anet-inbox log:\n%s", ib.logs.String())
		}
	})
	ib.hc = &http.Client{Timeout: 30 * time.Second, Transport: &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", filepath.Join(run, "inbox.sock"))
	}}}
	waitUntil(t, 60*time.Second, "anet-inbox serving", func() bool {
		var st map[string]any
		if ib.do("GET", "/v1/status", nil, &st) != nil {
			return false
		}
		ib.aid, _ = st["aid"].(string)
		return ib.aid != ""
	})
	return ib
}

func (ib *inboxProc) do(method, path string, body, out any) error {
	var rd io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		rd = bytes.NewReader(raw)
	}
	req, _ := http.NewRequest(method, "http://inbox"+path, rd)
	req.Header.Set("Content-Type", "application/json")
	resp, err := ib.hc.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 {
		return fmt.Errorf("%s %s: %d %s", method, path, resp.StatusCode, raw)
	}
	if out != nil {
		return json.Unmarshal(raw, out)
	}
	return nil
}

func (ib *inboxProc) must(t *testing.T, method, path string, body, out any) {
	t.Helper()
	if err := ib.do(method, path, body, out); err != nil {
		t.Fatal(err)
	}
}

// pair opens a pairing window and pairs the phone with it through the phone's node.
func (ib *inboxProc) pair(t *testing.T, p *phone) {
	t.Helper()
	var win struct {
		Code string `json:"code"`
		AID  string `json:"aid"`
	}
	ib.must(t, "POST", "/v1/pair", map[string]any{"minutes": 5}, &win)
	norm := strings.Map(func(r rune) rune {
		if r == ' ' || r == '-' {
			return -1
		}
		return r
	}, strings.ToUpper(win.Code))
	mac := hmac.New(sha256.New, []byte(norm))
	mac.Write([]byte("anet-inbox-pair/1\x00" + p.aid + "\x00" + win.AID))
	args := map[string]any{"proof": b64.EncodeToString(mac.Sum(nil)), "devices": []any{map[string]any{
		"aid": p.aid, "kind": "phone", "name": "E2E phone " + strings.ToUpper(p.name), "features": p.features(), "contract": "1.3"}}}
	var err error
	for i := 0; i < 5; i++ { // the node may still be connecting to the hub after its restart
		var raw json.RawMessage
		if raw, err = p.node.call(t, win.AID, "inbox.pair/1", args); err == nil {
			if !strings.Contains(string(raw), `"ok":true`) {
				t.Fatalf("pair %s: %s", p.name, raw)
			}
			return
		}
		if strings.Contains(err.Error(), "bad_proof") || strings.Contains(err.Error(), "bad_pair") {
			break
		}
		time.Sleep(3 * time.Second)
	}
	t.Fatalf("pair %s: %v", p.name, err)
}

// startTask declares an agent task and returns its id.
func (ib *inboxProc) startTask(t *testing.T, thread, title string) string {
	t.Helper()
	var out struct {
		ID string `json:"id"`
	}
	ib.must(t, "POST", "/v1/agent/tasks", map[string]any{"thread": thread, "agent": agentName, "app": "cli", "title": title}, &out)
	return out.ID
}

func (ib *inboxProc) finish(t *testing.T, id, state, text string, idle *int) {
	t.Helper()
	body := map[string]any{"state": state, "text": text, "agent": agentName}
	if idle != nil {
		body["idle_s"] = *idle
	}
	ib.must(t, "POST", "/v1/agent/tasks/"+id+"/finish", body, nil)
}

func (ib *inboxProc) ask(t *testing.T, task, text string, extra map[string]any) string {
	t.Helper()
	body := map[string]any{"text": text, "agent": agentName, "risk": 1, "ttl_s": 1800, "task_id": task, "source": "cli"}
	for k, v := range extra {
		body[k] = v
	}
	var out struct {
		ID string `json:"id"`
	}
	ib.must(t, "POST", "/v1/ask", body, &out)
	return out.ID
}

func (ib *inboxProc) deviceRing(t *testing.T, aid string) string {
	t.Helper()
	var out struct {
		Devices []struct {
			AID  string `json:"aid"`
			Ring string `json:"ring"`
		} `json:"devices"`
	}
	ib.must(t, "GET", "/v1/devices", nil, &out)
	for _, d := range out.Devices {
		if d.AID == aid {
			return d.Ring
		}
	}
	return ""
}

// ------------------------------------------------------------- ring pushes

type ringPush struct {
	hit      apnsHit
	collapse string
	sealed   string
	plain    []byte
	body     ringBody
}

// relayRegister registers a phone at the relay, with its ring hashes.
func relayRegister(t *testing.T, r *relay, p *phone, rings []string) map[string]any {
	t.Helper()
	req := map[string]any{"aid": p.aid, "apns_token": p.token, "env": "sandbox", "topics": []string{"wake", "alert"}}
	if rings != nil {
		req["rings"] = rings
	}
	raw, _ := json.Marshal(req)
	hr, _ := http.NewRequest(http.MethodPost, r.base+"/push/v1/register", bytes.NewReader(raw))
	auth.SignRequest(hr, p.ctrl, auth.ActionRegister, service, uint64(time.Now().UnixMilli()), raw)
	resp, err := http.DefaultClient.Do(hr)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	json.NewDecoder(resp.Body).Decode(&out)
	if resp.StatusCode != 200 {
		t.Fatalf("register %s: %d %v", p.name, resp.StatusCode, out)
	}
	return out
}

func relayUnregister(t *testing.T, r *relay, p *phone) {
	t.Helper()
	raw, _ := json.Marshal(map[string]any{"aid": p.aid})
	hr, _ := http.NewRequest(http.MethodPost, r.base+"/push/v1/unregister", bytes.NewReader(raw))
	auth.SignRequest(hr, p.ctrl, auth.ActionUnregister, service, uint64(time.Now().UnixMilli()), raw)
	resp, err := http.DefaultClient.Do(hr)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 200 {
		t.Fatalf("unregister %s: %d", p.name, resp.StatusCode)
	}
}

const ringPayloadFormat = `{"anet":{"c":%q,"s":%q,"v":1},"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},"content-available":1,"interruption-level":"time-sensitive","mutable-content":1,"sound":"default","thread-id":"anet"}}`

// ------------------------------------------------------------- the rig of one run

type wakeRule int

const (
	wakesEqual    wakeRule = iota // B received as many wakes as C (no ring, as in 0.4.0)
	wakesReplaced                 // C was woken, B was not: the ring replaced the wake
	wakesRingOnly                 // B was not woken (C as 0.4.0 decides)
	wakesKept                     // both were woken (B's ring did not go, or was not wanted)
	wakesAny                      // not compared (B itself answered)
)

type stepSpec struct {
	name   string
	rings  int
	wakes  wakeRule
	within time.Duration // how long the rings may take after act returns (default 20 s)
	differ bool          // B's copies may differ from C's
	noWait bool          // do not wait for the wake interval first
	act    func()
}

type stepResult struct {
	rings  []ringPush
	bMsgs  []json.RawMessage
	bRing  *ringReport
	bWakes []phoneCall
	cWakes []phoneCall
}

type capture struct {
	Scenario string            `json:"scenario"`
	At       int64             `json:"at"`
	Path     string            `json:"path"`
	Headers  map[string]string `json:"headers"`
	Payload  string            `json:"payload"`
	Body     string            `json:"body"`
}

type ringRun struct {
	t        *testing.T
	front    *ringFront
	proxy    *connectProxy
	relayDir string
	relays   []*relay
	cur      *relay
	ib       *inboxProc
	b, c     *phone
	captures []capture
	secrets  []string // must never appear in a push, a relay log or the Inbox log
	dumped   bool
}

func (r *ringRun) startRelay(bin, dir string) *relay {
	r.t.Helper()
	rl := startRelayBin(r.t, bin, dir)
	r.relays = append(r.relays, rl)
	r.cur = rl
	r.front.backend.Store(rl.base)
	return rl
}

func (r *ringRun) stopRelay() {
	r.front.backend.Store("")
	if r.cur != nil {
		r.cur.stop()
		r.cur = nil
	}
}

// rings returns every ring push the fake APNs of every relay received, oldest first, opened.
func (r *ringRun) rings() []ringPush {
	t := r.t
	t.Helper()
	var out []ringPush
	for _, rl := range r.relays {
		for _, h := range rl.fake.snapshot() {
			if h.H.Get("Apns-Push-Type") != "alert" {
				continue
			}
			var pl struct {
				Anet struct {
					C string `json:"c"`
					S string `json:"s"`
					V int    `json:"v"`
				} `json:"anet"`
			}
			json.Unmarshal([]byte(h.Body), &pl)
			p := ringPush{hit: h, collapse: pl.Anet.C, sealed: pl.Anet.S}
			plain, err := r.b.keys.open(p.collapse, p.sealed)
			if err != nil {
				t.Errorf("a ring push does not open with S: %v", err)
			}
			p.plain = plain
			json.Unmarshal(plain, &p.body)
			out = append(out, p)
		}
	}
	return out
}

// checkPush applies to one ring push what 3.7 fixes for every ring, and records it.
func (r *ringRun) checkPush(scenario string, p ringPush) {
	t := r.t
	t.Helper()
	h := p.hit
	if h.Path != "/3/device/"+r.b.token {
		t.Errorf("%s: ring to %s, want B's token", scenario, h.Path)
	}
	if h.H.Get("Apns-Priority") != "10" || h.H.Get("Apns-Topic") != "chat.anet.hi" || h.H.Get("Apns-Collapse-Id") != p.collapse {
		t.Errorf("%s: headers %v", scenario, h.H)
	}
	exp, _ := strconv.ParseInt(h.H.Get("Apns-Expiration"), 10, 64)
	if d := exp - h.At.Add(4*time.Hour).Unix(); d < -60 || d > 5 {
		t.Errorf("%s: apns-expiration %d is not 4 h after the push", scenario, exp)
	}
	if want := fmt.Sprintf(ringPayloadFormat, p.collapse, p.sealed); h.Body != want {
		t.Errorf("%s: payload\n%s\nwant\n%s", scenario, h.Body, want)
	}
	if len(p.collapse) != 22 || len(p.sealed) != 2086 {
		t.Errorf("%s: collapse %d and sealed %d characters", scenario, len(p.collapse), len(p.sealed))
	}
	if want := r.b.keys.collapse(p.body.group()); p.collapse != want {
		t.Errorf("%s: collapse %s, want HMAC(K_col, %s) = %s", scenario, p.collapse, p.body.group(), want)
	}
	if p.body.V != 1 || p.body.At == 0 || p.body.Sent < p.body.At || p.body.Sent > h.At.Unix()+1 {
		t.Errorf("%s: body %s", scenario, p.plain)
	}
	for _, leak := range r.secrets {
		if leak != "" && strings.Contains(h.Body, leak) {
			t.Errorf("%s: the push carries %.12s...", scenario, leak)
		}
	}
	if p.body.Body != "" && strings.Contains(h.Body, p.body.Body) {
		t.Errorf("%s: the push carries the body text in clear", scenario)
	}
	hd := map[string]string{}
	for _, k := range []string{"apns-push-type", "apns-priority", "apns-topic", "apns-collapse-id", "apns-expiration"} {
		hd[k] = h.H.Get(k)
	}
	r.captures = append(r.captures, capture{Scenario: scenario, At: h.At.Unix(), Path: h.Path, Headers: hd, Payload: h.Body, Body: string(p.plain)})
}

func (r *ringRun) lastWake() time.Time {
	var last time.Time
	for _, p := range []*phone{r.b, r.c} {
		for _, w := range p.wakes() {
			if w.At.After(last) {
				last = w.At
			}
		}
	}
	return last
}

func ids(msgs []json.RawMessage) []string {
	var out []string
	for _, m := range msgs {
		var x struct {
			ID   string `json:"id"`
			Kind string `json:"kind"`
		}
		json.Unmarshal(m, &x)
		out = append(out, x.Kind+":"+x.ID)
	}
	return out
}

// step runs one scenario: it waits until both phones' wake intervals have passed, acts, waits for
// the rings it expects and a little longer, has both phones fetch, and compares.
func (r *ringRun) step(s stepSpec) stepResult {
	t := r.t
	t.Helper()
	if !s.noWait {
		if wait := time.Until(r.lastWake().Add((wakeEveryS + 2) * time.Second)); wait > 0 {
			time.Sleep(wait)
		}
	}
	n0, bw0, cw0 := len(r.rings()), len(r.b.wakes()), len(r.c.wakes())
	start := time.Now()
	s.act()
	within := s.within
	if within == 0 {
		within = 20 * time.Second
	}
	deadline := time.Now().Add(within)
	for len(r.rings()) < n0+s.rings && time.Now().Before(deadline) {
		time.Sleep(200 * time.Millisecond)
	}
	time.Sleep(4 * time.Second) // wakes, and rings beyond those expected
	all := r.rings()
	res := stepResult{rings: all[n0:]}
	if len(res.rings) != s.rings {
		t.Errorf("%s: %d ring pushes, want %d", s.name, len(res.rings), s.rings)
	}
	for _, p := range res.rings {
		r.checkPush(s.name, p)
	}
	res.bWakes, res.cWakes = r.b.wakes()[bw0:], r.c.wakes()[cw0:]
	var cMsgs []json.RawMessage
	var cRing *ringReport
	res.bMsgs, res.bRing = r.b.syncAll(t, r.ib.aid)
	cMsgs, cRing = r.c.syncAll(t, r.ib.aid)
	if cRing != nil {
		t.Errorf("%s: C, without the feature ring, got a ring report %+v", s.name, cRing)
	}
	if !s.differ && !slices.Equal(ids(res.bMsgs), ids(cMsgs)) {
		t.Errorf("%s: B fetched %v, C fetched %v", s.name, ids(res.bMsgs), ids(cMsgs))
	}
	nb, nc := len(res.bWakes), len(res.cWakes)
	ok := true
	switch s.wakes {
	case wakesEqual:
		ok = nb == nc
	case wakesReplaced:
		ok = nb == 0 && nc >= 1
	case wakesRingOnly:
		ok = nb == 0
	case wakesKept:
		ok = nb >= 1 && nc >= 1
	}
	if !ok {
		t.Errorf("%s: wakes B %d, C %d (rule %d)", s.name, nb, nc, s.wakes)
	}
	t.Logf("%s: %d rings, wakes B %d C %d, copies %d, %v", s.name, len(res.rings), nb, nc, len(res.bMsgs), time.Since(start).Round(time.Second))
	if t.Failed() && !r.dumped {
		r.dumped = true // the copies of the first step that failed, for the diagnosis
		for _, m := range res.bMsgs {
			t.Logf("  B fetched %.600s", m)
		}
	}
	return res
}

func wantBody(t *testing.T, scenario string, p ringPush, kind, ref string, urgency int) {
	t.Helper()
	if p.body.Kind != kind || p.body.Ref != ref || p.body.Urgency != urgency || p.body.Agent != agentName {
		t.Errorf("%s: ring body %s, want kind %s ref %s urgency %d", scenario, p.plain, kind, ref, urgency)
	}
}

// checkWakeBytes checks that every call to a phone was a wake with the exact 0.4.0 bytes and a
// counter that only goes up.
func checkWakeBytes(t *testing.T, p *phone, inboxAID string) {
	t.Helper()
	last := int64(0)
	for _, w := range p.wakes() {
		var n int64
		if _, err := fmt.Sscanf(w.Args, `{"kind":"wake","n":%d}`, &n); err != nil || w.Args != fmt.Sprintf(`{"kind":"wake","n":%d}`, n) {
			t.Errorf("phone %s received %q, not a wake", p.name, w.Args)
			continue
		}
		if n <= last {
			t.Errorf("phone %s: wake counter %d after %d", p.name, n, last)
		}
		last = n
		if w.Caller != "" && w.Caller != inboxAID {
			t.Errorf("phone %s: a wake from %s", p.name, w.Caller)
		}
	}
}

// ------------------------------------------------------------- the test

func TestRingEndToEnd(t *testing.T) {
	if rigDir == "" || script == "" || binary == "" || hubURL == "" || inboxBin == "" {
		t.Skip("run through server/push/scripts/e2e-ring.sh with ANET_INBOX_BIN set to ANet Inbox 0.4.1")
	}
	tmp := t.TempDir()
	caPEM, leaf := testCA(t)
	caPath := filepath.Join(tmp, "ring-ca.pem")
	os.WriteFile(caPath, caPEM, 0o600)

	r := &ringRun{t: t, relayDir: filepath.Join(tmp, "relay")}
	r.front = startFront(t, leaf)
	r.proxy = startProxy(t, strings.TrimPrefix(r.front.srv.URL, "https://"))
	r.startRelay(binary, r.relayDir)

	// Phones first (their nodes restart with message.send/1 served here), then the Inbox on A.
	r.b, r.c = newPhone(t, "b", true), newPhone(t, "c", false)
	for _, p := range []*phone{r.b, r.c} {
		p.node.restart(t)
		p.node.publish(t, map[string]any{"id": "message.send/1", "allow_only": true, "per_caller_per_min": 60, "per_caller_inflight": 4,
			"max_args_bytes": 16384, "discard": true})
	}
	nodeA := rigNode(t, "a")
	r.ib = startInbox(t, nodeA, r.proxy.ln.Addr().String(), caPath)
	if a := nodeA.aid(t); a != r.ib.aid {
		t.Fatalf("the Inbox serves %s, node A is %s", r.ib.aid, a)
	}
	r.secrets = []string{r.b.aid, r.b.token, r.b.keys.tokenText(), b64.EncodeToString(r.b.secret), r.c.aid, r.c.token}
	r.ib.must(t, "POST", "/v1/routing", map[string]any{"ring_hosts": []string{ringHost}, "phone_ring": true,
		"phone_wake_every_s": wakeEveryS, "away_after_s": awayAfterS}, nil)

	// 2. Pairing, hello with the ring declaration, registration with the ring hash.
	r.ib.pair(t, r.b)
	r.ib.pair(t, r.c)
	r.b.wantArmed(t, "hello", r.b.hello(t, r.ib.aid))
	if rep := r.c.hello(t, r.ib.aid); rep != nil {
		t.Errorf("hello of C without ring answered a ring report %+v", rep)
	}
	reg := relayRegister(t, r.cur, r.b, []string{r.b.keys.tokenHash()})
	if fs, _ := reg["features"].([]any); len(fs) != 1 || fs[0] != "ring" || reg["rings_taken"] != nil {
		t.Errorf("registration answer %v", reg)
	}
	relayRegister(t, r.cur, r.c, nil)
	if st := r.ib.deviceRing(t, r.b.aid); st != "armed" {
		t.Errorf("GET /v1/devices: B's ring %q", st)
	}

	// The tasks of the scenarios, started at once so that their start copies are one burst.
	task := map[string]string{}
	for _, k := range []string{"done", "failed", "idle", "ask", "two", "present", "text", "progress", "presence", "quiet", "attention",
		"unknown", "rearmed", "unsupported", "back", "outage"} {
		task[k] = r.ib.startTask(t, "e2e-"+k, "E2E "+k)
	}
	time.Sleep(3 * time.Second)
	r.b.syncAll(t, r.ib.aid)
	r.c.syncAll(t, r.ib.aid)

	// 3. Scenarios through the Inbox's local interface.
	res := r.step(stepSpec{name: "task finished", rings: 1, wakes: wakesReplaced, act: func() {
		r.ib.finish(t, task["done"], "done", "The flaky login test is fixed; all 214 tests pass.", nil)
	}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "task finished", p, "done", task["done"], 1)
		if p.body.Title != "E2E done" || p.body.Body != "The flaky login test is fixed; all 214 tests pass." || p.body.Ask != nil {
			t.Errorf("task finished: body %s", p.plain)
		}
	}
	r.b.wantArmed(t, "sync after a ring", res.bRing)

	res = r.step(stepSpec{name: "task failed", rings: 1, wakes: wakesReplaced, act: func() {
		r.ib.finish(t, task["failed"], "failed", "The migration stopped: the disk is full.", nil)
	}})
	if len(res.rings) == 1 {
		wantBody(t, "task failed", res.rings[0], "failed", task["failed"], 2)
	}

	idle := 5
	r.step(stepSpec{name: "finish_task with idle_s below the threshold", rings: 0, wakes: wakesEqual, act: func() {
		r.ib.finish(t, task["idle"], "done", "Finished while the owner typed.", &idle)
	}})

	var askID string
	res = r.step(stepSpec{name: "request, owner away", rings: 1, wakes: wakesReplaced, act: func() {
		askID = r.ib.ask(t, task["ask"], "Bash: go test ./...", nil)
	}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "request, owner away", p, "ask", askID, 2)
		if p.body.ID != askID || p.body.Task != task["ask"] || p.body.Body != "Bash: go test ./..." || p.body.Ask == nil ||
			p.body.Ask.Type != "approval" || p.body.Ask.Risk != 1 || p.body.Ask.Expires == 0 {
			t.Errorf("request: body %s", p.plain)
		}
	}

	r.step(stepSpec{name: "request answered by B", rings: 0, wakes: wakesAny, differ: true, act: func() {
		zero := 0
		msg := map[string]any{"id": "e2e-" + randHex(6), "kind": "answer", "at": time.Now().Unix(), "reply_to": askID,
			"answer": map[string]any{"choice": &zero, "via": "app"}}
		raw, err := r.b.node.call(t, r.ib.aid, "message.send/1", msg)
		if err != nil || !strings.Contains(string(raw), `"accepted":true`) {
			t.Errorf("B's answer: %v %s", err, raw)
		}
	}})

	var two [2]string
	res = r.step(stepSpec{name: "two concurrent requests of one task", rings: 2, wakes: wakesReplaced, act: func() {
		two[0] = r.ib.ask(t, task["two"], "Write: internal/server/ring.go", nil)
		two[1] = r.ib.ask(t, task["two"], "Bash: git push origin wp/ring-push", nil)
	}})
	collapseOf := map[string]string{}
	if len(res.rings) == 2 {
		for _, p := range res.rings {
			wantBody(t, "two requests", p, "ask", p.body.ID, 2)
			collapseOf[p.body.Ref] = p.collapse
		}
		if res.rings[0].collapse == res.rings[1].collapse || collapseOf[two[0]] == "" || collapseOf[two[1]] == "" {
			t.Errorf("two requests: collapse values %v for %v", collapseOf, two)
		}
	}
	res = r.step(stepSpec{name: "request decided locally", rings: 1, wakes: wakesRingOnly, act: func() {
		zero := 0
		r.ib.must(t, "POST", "/v1/panel/answer", map[string]any{"id": two[0], "inbox": "", "choice": &zero}, nil)
	}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "close ring", p, "close", two[0], 0)
		if p.collapse != collapseOf[two[0]] || p.body.Close == nil || p.body.Close.Reason != "answered" || p.body.Title != "" || p.body.Body != "" {
			t.Errorf("close ring: collapse %s (request %s), body %s", p.collapse, collapseOf[two[0]], p.plain)
		}
	}
	res = r.step(stepSpec{name: "request withdrawn", rings: 1, wakes: wakesRingOnly, act: func() {
		r.ib.must(t, "POST", "/v1/ask/cancel", map[string]any{"id": two[1]}, nil)
	}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "close ring of a withdrawn request", p, "close", two[1], 0)
		if p.collapse != collapseOf[two[1]] || p.body.Close == nil || p.body.Close.Reason != "cancelled" {
			t.Errorf("withdrawn: collapse %s (request %s), body %s", p.collapse, collapseOf[two[1]], p.plain)
		}
	}

	var presentAsk string
	var created time.Time
	r.step(stepSpec{name: "request, owner present", rings: 0, wakes: wakesKept, act: func() {
		created = time.Now()
		presentAsk = r.ib.ask(t, task["present"], "Bash: make release", map[string]any{"present": true})
	}})
	res = r.step(stepSpec{name: "request, owner present then away", rings: 1, wakes: wakesRingOnly, noWait: true, within: 100 * time.Second, act: func() {}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "present then away", p, "ask", presentAsk, 2)
		if d := p.hit.At.Sub(created); d < awayAfterS*time.Second {
			t.Errorf("present then away: rang %v after the request, before the owner counted as away", d)
		}
	}
	r.step(stepSpec{name: "close of the request rung after the check", rings: 1, wakes: wakesRingOnly, act: func() {
		r.ib.must(t, "POST", "/v1/ask/cancel", map[string]any{"id": presentAsk}, nil)
	}})

	r.step(stepSpec{name: "text", rings: 0, wakes: wakesEqual, act: func() {
		r.ib.must(t, "POST", "/v1/agent/tasks/"+task["text"]+"/say", map[string]any{"text": "The build is green on the second try."}, nil)
	}})
	r.step(stepSpec{name: "progress", rings: 0, wakes: wakesEqual, act: func() {
		r.ib.must(t, "POST", "/v1/agent/tasks/"+task["progress"]+"/status", map[string]any{"state": "running", "step": "Running the tests", "ev": "milestone"}, nil)
	}})
	r.step(stepSpec{name: "owner present", rings: 0, wakes: wakesEqual, act: func() {
		r.ib.must(t, "POST", "/v1/presence", map[string]any{"present": true, "ttl_s": 120}, nil)
		r.ib.finish(t, task["presence"], "done", "Finished while the owner was at the computer.", nil)
	}})
	r.ib.must(t, "POST", "/v1/presence", map[string]any{"present": false}, nil)

	var quietEnd time.Time
	var quietAsk string
	res = r.step(stepSpec{name: "request held in quiet hours", rings: 1, wakes: wakesReplaced, within: 200 * time.Second, act: func() {
		now := time.Now()
		from := now.Truncate(time.Minute)
		quietEnd = from.Add(2 * time.Minute)
		if quietEnd.Sub(now) < 70*time.Second {
			quietEnd = quietEnd.Add(time.Minute)
		}
		r.ib.must(t, "POST", "/v1/routing", map[string]any{"quiet": map[string]any{"phone": map[string]any{
			"on": true, "from": from.Format("15:04"), "to": quietEnd.Format("15:04"), "asks": "hold"}}}, nil)
		quietAsk = r.ib.ask(t, task["quiet"], "Bash: rm -rf build", nil)
		time.Sleep(10 * time.Second)
		if n := len(r.rings()); n > 0 && r.rings()[n-1].body.Ref == quietAsk {
			t.Errorf("quiet hours: the held request rang at once")
		}
	}})
	r.ib.must(t, "POST", "/v1/routing", map[string]any{"quiet": map[string]any{"phone": map[string]any{"on": false}}}, nil)
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "quiet hours", p, "ask", quietAsk, 2)
		if p.hit.At.Before(quietEnd) {
			t.Errorf("quiet hours: rang at %v, before the end %v", p.hit.At, quietEnd)
		}
	}
	r.step(stepSpec{name: "close of the held request", rings: 1, wakes: wakesRingOnly, act: func() {
		r.ib.must(t, "POST", "/v1/ask/cancel", map[string]any{"id": quietAsk}, nil)
	}})

	res = r.step(stepSpec{name: "attention in a shown task", rings: 1, wakes: wakesEqual, act: func() {
		r.ib.must(t, "POST", "/v1/turns", map[string]any{"event": "attention", "task_id": task["attention"], "text": "Confirm the deployment at the terminal."}, nil)
	}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "attention", p, "attention", task["attention"], 2)
		if p.body.Task != task["attention"] || p.body.Body != "Confirm the deployment at the terminal." || !strings.HasPrefix(p.body.ID, "n-") {
			t.Errorf("attention: body %s", p.plain)
		}
	}
	res = r.step(stepSpec{name: "attention without a task shown", rings: 1, wakes: wakesReplaced, act: func() {
		r.ib.must(t, "POST", "/v1/turns", map[string]any{"event": "attention", "source": "cli", "source_ref": "e2e-session-" + randHex(4),
			"thread": "e2e-notice", "agent": agentName, "text": "Waiting for input at the computer."}, nil)
	}})
	if len(res.rings) == 1 {
		wantBody(t, "attention notice", res.rings[0], "attention", res.rings[0].body.Ref, 2)
	}

	// 4. Failure paths.
	frontN := len(r.front.snapshot())
	res = r.step(stepSpec{name: "unregistered: unknown_ring", rings: 0, wakes: wakesKept, act: func() {
		relayUnregister(t, r.cur, r.b)
		r.ib.finish(t, task["unknown"], "done", "Finished after the phone left the relay.", nil)
	}})
	if calls := r.front.snapshot()[frontN:]; len(calls) != 1 || calls[0].Status != 404 || calls[0].Reason != "unknown_ring" {
		t.Errorf("unknown_ring: ring calls %+v", calls)
	}
	if res.bRing == nil || res.bRing.State != "unknown_ring" {
		t.Errorf("B's sync after unknown_ring: %+v", res.bRing)
	}
	if st := r.ib.deviceRing(t, r.b.aid); st != "unknown_ring" {
		t.Errorf("GET /v1/devices after unknown_ring: %q", st)
	}
	if h := r.cur.health(t); h["rings_unknown"] == nil || h["rings_unknown"].(float64) < 1 {
		t.Errorf("admin health after unknown_ring: %v", h)
	}
	relayRegister(t, r.cur, r.b, []string{r.b.keys.tokenHash()})
	r.b.wantArmed(t, "hello after unknown_ring", r.b.hello(t, r.ib.aid))
	r.step(stepSpec{name: "registered and declared again", rings: 1, wakes: wakesReplaced, act: func() {
		r.ib.finish(t, task["rearmed"], "done", "Finished after the phone came back.", nil)
	}})

	if relay02Bin != "" {
		r.stopRelay()
		old := r.startRelay(relay02Bin, filepath.Join(tmp, "relay-0.2"))
		raw, _ := json.Marshal(map[string]any{"aid": r.b.aid, "apns_token": r.b.token, "env": "sandbox", "topics": []string{"wake", "alert"}})
		hr, _ := http.NewRequest(http.MethodPost, old.base+"/push/v1/register", bytes.NewReader(raw))
		auth.SignRequest(hr, r.b.ctrl, auth.ActionRegister, service, uint64(time.Now().UnixMilli()), raw)
		if resp, err := http.DefaultClient.Do(hr); err == nil {
			resp.Body.Close()
		}
		frontN = len(r.front.snapshot())
		res = r.step(stepSpec{name: "relay 0.2: unsupported", rings: 0, wakes: wakesKept, act: func() {
			r.ib.finish(t, task["unsupported"], "done", "Finished behind an older relay.", nil)
		}})
		if calls := r.front.snapshot()[frontN:]; len(calls) != 1 || calls[0].Status != 404 || calls[0].Reason != "" {
			t.Errorf("relay 0.2: ring calls %+v", calls)
		}
		if res.bRing == nil || res.bRing.State != "unsupported" {
			t.Errorf("B's sync behind relay 0.2: %+v", res.bRing)
		}
		r.stopRelay()
		r.startRelay(binary, r.relayDir)
		r.b.wantArmed(t, "hello after relay 0.3.0 is back", r.b.hello(t, r.ib.aid))
		r.step(stepSpec{name: "relay 0.3.0 back", rings: 1, wakes: wakesReplaced, act: func() {
			r.ib.finish(t, task["back"], "done", "Finished after the relay upgrade.", nil)
		}})
	} else {
		t.Log("ANET_PUSH_02_BIN is not set: the relay 0.2 step is skipped")
	}

	frontN = len(r.front.snapshot())
	var outageAt time.Time
	res = r.step(stepSpec{name: "relay stopped for 3 minutes", rings: 1, wakes: wakesRingOnly, within: 8 * time.Minute, act: func() {
		r.stopRelay()
		outageAt = time.Now()
		r.ib.finish(t, task["outage"], "done", "Finished while the relay was down.", nil)
		time.Sleep(3 * time.Minute)
		if n := len(r.front.snapshot()) - frontN; n < 2 {
			t.Errorf("relay stopped: %d ring attempts in 3 minutes, want the retries", n)
		}
		r.startRelay(binary, r.relayDir)
	}})
	if len(res.rings) == 1 {
		p := res.rings[0]
		wantBody(t, "outage", p, "done", task["outage"], 1)
		t.Logf("relay stopped: the ring arrived %v after the event", p.hit.At.Sub(outageAt).Round(time.Second))
	}
	for _, c := range r.front.snapshot()[frontN:] {
		if c.Status != 502 && c.Status != 202 {
			t.Errorf("relay stopped: a ring call answered %d", c.Status)
		}
	}

	// Across the run.
	checkWakeBytes(t, r.b, r.ib.aid)
	checkWakeBytes(t, r.c, r.ib.aid)
	for _, h := range r.proxy.snapshot() {
		if h != ringHost+":443" {
			t.Errorf("the Inbox tunnelled to %s", h)
		}
	}
	for _, c := range r.front.snapshot() {
		if !strings.HasPrefix(c.UA, "anet-inbox/") {
			t.Errorf("ring call with User-Agent %q", c.UA)
		}
	}
	for _, rl := range r.relays {
		for _, h := range rl.fake.snapshot() {
			if h.Path == "/3/device/"+r.c.token {
				t.Errorf("the relay pushed to C: %s", h.Body)
			}
		}
		logs := rl.logs.String()
		for _, leak := range r.secrets {
			if strings.Contains(logs, leak) {
				t.Errorf("a relay log carries %.12s...", leak)
			}
		}
	}
	if h := r.cur.health(t); h["rings_accepted"] == nil || h["rings_accepted"].(float64) < 1 {
		t.Errorf("admin health at the end: %v", h)
	}
	ilog := r.ib.logs.String()
	for _, leak := range []string{b64.EncodeToString(r.b.secret), r.b.keys.tokenText(), ringURL} {
		if strings.Contains(ilog, leak) {
			t.Errorf("the Inbox log carries %.12s...", leak)
		}
	}

	// 5. The captures for swift test --filter RingE2E.
	out := ringOut
	if out == "" {
		out = filepath.Join(rigDir, "ring-e2e-out")
	}
	os.MkdirAll(out, 0o700)
	doc := map[string]any{"v": 1, "secret": b64.EncodeToString(r.b.secret), "url": ringURL, "tag": ringTag(r.b.secret, ringURL),
		"token_hash": r.b.keys.tokenHash(), "pushes": r.captures}
	raw, _ := json.MarshalIndent(doc, "", "  ")
	if err := os.WriteFile(filepath.Join(out, "ring-e2e.json"), append(raw, '\n'), 0o600); err != nil {
		t.Error(err)
	}
	t.Logf("%d ring pushes written to %s", len(r.captures), filepath.Join(out, "ring-e2e.json"))
}
