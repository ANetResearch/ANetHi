package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"flag"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
)

func TestLoopbackOnly(t *testing.T) {
	for addr, ok := range map[string]bool{
		"127.0.0.1:8099": true, "[::1]:8099": true, "localhost:8099": true, "127.9.9.9:1": true,
		"0.0.0.0:8099": false, ":8099": false, "10.0.0.5:8099": false, "[::]:8099": false, "8.149.141.115:8099": false,
		"nonsense": false,
	} {
		if err := loopback(addr); (err == nil) != ok {
			t.Errorf("%s: %v", addr, err)
		}
	}
}

func TestKeyConfigs(t *testing.T) {
	t.Setenv("CREDENTIALS_DIRECTORY", "/run/credentials/anet-push.service")
	k, err := keyConfigs("${CREDENTIALS_DIRECTORY}/apns.p8", "ABCDE12345", "TEAMID1234", "", "", "", "")
	if err != nil {
		t.Fatal(err)
	}
	want := apns.KeyConfig{File: "/run/credentials/anet-push.service/apns.p8", KeyID: "ABCDE12345", TeamID: "TEAMID1234"}
	if k["sandbox"] != want || k["production"] != want {
		t.Fatalf("%+v", k)
	}
	// separate keys per environment override the shared one
	k, err = keyConfigs("a.p8", "AAAAAAAAAA", "TEAMID1234", "sb.p8", "SSSSSSSSSS", "", "")
	if err != nil || k["sandbox"].File != "sb.p8" || k["sandbox"].KeyID != "SSSSSSSSSS" || k["production"].File != "a.p8" {
		t.Fatalf("%+v %v", k, err)
	}
	for _, args := range [][]string{{"", "", "", "", "", "", ""}, {"a.p8", "", "T", "", "", "", ""}, {"a.p8", "K", "", "", "", "", ""}} {
		if _, err := keyConfigs(args[0], args[1], args[2], args[3], args[4], args[5], args[6]); err == nil {
			t.Errorf("accepted %v", args)
		}
	}
}

func TestEnvFlags(t *testing.T) {
	t.Setenv("ANET_PUSH_LISTEN", "127.0.0.1:9999")
	t.Setenv("ANET_PUSH_APNS_DRY_RUN", "true")
	fs := flag.NewFlagSet("x", flag.ContinueOnError)
	listen := fs.String("listen", "127.0.0.1:8099", "")
	dry := fs.Bool("apns-dry-run", false, "")
	other := fs.String("data-dir", "d", "")
	if err := parse(fs, []string{"-data-dir", "e"}); err != nil {
		t.Fatal(err)
	}
	if *listen != "127.0.0.1:9999" || !*dry || *other != "e" {
		t.Fatalf("%s %v %s", *listen, *dry, *other)
	}
	// a command-line flag beats the environment
	fs = flag.NewFlagSet("x", flag.ContinueOnError)
	listen = fs.String("listen", "", "")
	parse(fs, []string{"-listen", "127.0.0.1:1"})
	if *listen != "127.0.0.1:1" {
		t.Fatal(*listen)
	}
}

func TestListenUnixModeAndStaleSocket(t *testing.T) {
	p := filepath.Join(t.TempDir(), "s.sock")
	l, err := listenUnix(p, 0o660)
	if err != nil {
		t.Fatal(err)
	}
	fi, _ := os.Stat(p)
	if fi.Mode().Perm() != 0o660 {
		t.Fatalf("mode %v", fi.Mode())
	}
	l.Close()
	os.WriteFile(p+".x", nil, 0o600)
	if l2, err := listenUnix(p, 0o660); err != nil { // the previous run's socket file is replaced
		t.Fatal(err)
	} else {
		l2.Close()
	}
}

func TestDryRunSender(t *testing.T) {
	if res := (dryRun{}).Send(context.Background(), apns.Notification{Token: "t", PushType: "background"}); !res.OK() {
		t.Fatalf("%+v", res)
	}
}

func TestSendTest(t *testing.T) {
	var gotType, gotPath, gotBody, gotCollapse, gotPrio string
	status := 200
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotType, gotPath = r.Header.Get("apns-push-type"), r.URL.Path
		gotCollapse, gotPrio = r.Header.Get("apns-collapse-id"), r.Header.Get("apns-priority")
		b, _ := io.ReadAll(r.Body)
		gotBody = string(b)
		w.WriteHeader(status)
		if status != 200 {
			w.Write([]byte(`{"reason":"BadDeviceToken"}`))
		}
	}))
	srv.EnableHTTP2 = true
	srv.StartTLS()
	defer srv.Close()
	dir := t.TempDir()
	ca := filepath.Join(dir, "ca.pem")
	os.WriteFile(ca, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: srv.Certificate().Raw}), 0o600)
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	key := filepath.Join(dir, "k.p8")
	os.WriteFile(key, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)
	tok := strings.Repeat("ab", 32)
	base := []string{"-token", tok, "-apns-key-file", key, "-apns-key-id", "ABCDE12345", "-apns-host", srv.URL, "-apns-ca-file", ca}
	if err := sendtest(append([]string{"-type", "wake"}, base...)); err != nil {
		t.Fatal(err)
	}
	if gotType != "background" || gotPath != "/3/device/"+tok || gotBody != `{"aps":{"content-available":1}}` {
		t.Fatalf("%s %s %s", gotType, gotPath, gotBody)
	}
	if err := sendtest(append([]string{"-type", "alert", "-env", "production"}, base...)); err != nil || gotType != "alert" {
		t.Fatalf("%v %s", err, gotType)
	}
	// --ring: the payload of a ring push, random bytes as the sealed body
	if err := sendtest(append([]string{"--ring"}, base...)); err != nil {
		t.Fatal(err)
	}
	var p struct {
		Anet struct {
			C string `json:"c"`
			S string `json:"s"`
			V int    `json:"v"`
		} `json:"anet"`
		Aps map[string]any `json:"aps"`
	}
	if err := json.Unmarshal([]byte(gotBody), &p); err != nil {
		t.Fatalf("%v %s", err, gotBody)
	}
	if gotType != "alert" || gotPrio != "10" || len(p.Anet.C) != 22 || len(p.Anet.S) != 2086 || p.Anet.V != 1 || gotCollapse != p.Anet.C ||
		p.Aps["sound"] != "default" || p.Aps["interruption-level"] != "time-sensitive" {
		t.Fatalf("ring sendtest: %s %s %s %s", gotType, gotPrio, gotCollapse, gotBody)
	}
	if want := string(apns.RingPayload(p.Anet.S, p.Anet.C)); gotBody != want {
		t.Fatalf("ring sendtest payload is not RingPayload: %s", gotBody)
	}
	status = 400
	if err := sendtest(base); err == nil || !strings.Contains(err.Error(), "BadDeviceToken") {
		t.Fatalf("%v", err)
	}
	for _, bad := range [][]string{{"-token", "x"}, append([]string{"-env", "moon"}, base...), append([]string{"-type", "loud"}, base...)} {
		if err := sendtest(bad); err == nil {
			t.Errorf("accepted %v", bad)
		}
	}
}

func TestCheckCommand(t *testing.T) {
	if err := check([]string{"-hub-db", filepath.Join(t.TempDir(), "none.db")}); err == nil {
		t.Fatal("check passed on a missing file")
	}
}
