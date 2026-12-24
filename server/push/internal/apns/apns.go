// Package apns is a small APNs HTTP/2 provider client with token (JWT ES256) authentication.
// The standard library speaks HTTP/2 over TLS, so there is no dependency.
package apns

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"sync"
	"time"
)

// Hosts of the two APNs environments.
const (
	HostSandbox    = "https://api.sandbox.push.apple.com"
	HostProduction = "https://api.push.apple.com"
)

// Push types.
const (
	TypeBackground   = "background"
	TypeAlert        = "alert"
	TypeLiveActivity = "liveactivity"
)

// TokenRefresh is how long a provider token is reused. Apple: refresh no more than once every 20
// minutes and no less than once every 60.
const TokenRefresh = 40 * time.Minute

// KeyConfig names one .p8 signing key.
type KeyConfig struct {
	File   string
	KeyID  string
	TeamID string
}

// Notification is one request to APNs.
type Notification struct {
	Env        string // "sandbox" | "production"
	Token      string // hex device or activity token
	PushType   string
	Topic      string
	Priority   int // 1, 5 or 10
	CollapseID string
	Expiration time.Time // zero means apns-expiration 0: try once, do not store
	Payload    []byte
}

// Result is APNs' answer. Status 0 with Err set means no answer was received.
type Result struct {
	Status    int
	Reason    string
	ApnsID    string
	Timestamp int64 // 410: ms since epoch at which APNs confirmed the token dead
	Err       error
}

// OK reports a 200.
func (r Result) OK() bool { return r.Err == nil && r.Status == http.StatusOK }

// Dead reports that the token must be deleted: it will never work again.
func (r Result) Dead() bool {
	if r.Status == http.StatusGone {
		return true
	}
	return r.Status == http.StatusBadRequest && (r.Reason == "BadDeviceToken" || r.Reason == "DeviceTokenNotForTopic")
}

// Retryable reports that trying again later may work.
func (r Result) Retryable() bool {
	return r.Err != nil || r.Status == http.StatusTooManyRequests || r.Status >= 500
}

// Client sends notifications.
type Client struct {
	Hosts map[string]string // env -> base URL
	Keys  map[string]KeyConfig
	HTTP  *http.Client
	Now   func() time.Time

	mu      sync.Mutex
	signers map[KeyConfig]*tokenSource
}

// NewClient builds a client. hosts overrides the Apple hosts (tests); caFile adds a trusted
// root for them (tests). keys maps an environment to its signing key.
func NewClient(keys map[string]KeyConfig, hosts map[string]string, caFile string) (*Client, error) {
	if hosts == nil {
		hosts = map[string]string{"sandbox": HostSandbox, "production": HostProduction}
	}
	tr := &http.Transport{
		ForceAttemptHTTP2:   true,
		TLSClientConfig:     &tls.Config{MinVersion: tls.VersionTLS12},
		MaxIdleConnsPerHost: 4,
		IdleConnTimeout:     10 * time.Minute,
		TLSHandshakeTimeout: 10 * time.Second,
	}
	if caFile != "" {
		pem, err := os.ReadFile(caFile)
		if err != nil {
			return nil, err
		}
		pool := x509.NewCertPool()
		if !pool.AppendCertsFromPEM(pem) {
			return nil, errors.New("apns: no certificate in the CA file")
		}
		tr.TLSClientConfig.RootCAs = pool
	}
	c := &Client{Hosts: hosts, Keys: keys, HTTP: &http.Client{Transport: tr, Timeout: 20 * time.Second}}
	for _, k := range keys { // fail at start, not at the first push
		if _, err := c.source(k); err != nil {
			return nil, err
		}
	}
	return c, nil
}

func (c *Client) now() time.Time {
	if c.Now != nil {
		return c.Now()
	}
	return time.Now()
}

type tokenSource struct {
	key    *ecdsa.PrivateKey
	cfg    KeyConfig
	mu     sync.Mutex
	token  string
	issued time.Time
}

func (c *Client) source(k KeyConfig) (*tokenSource, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if ts := c.signers[k]; ts != nil {
		return ts, nil
	}
	key, err := LoadKey(k.File)
	if err != nil {
		return nil, err
	}
	if len(k.KeyID) != 10 || len(k.TeamID) != 10 {
		return nil, errors.New("apns: key id and team id are 10 characters each")
	}
	if c.signers == nil {
		c.signers = map[KeyConfig]*tokenSource{}
	}
	ts := &tokenSource{key: key, cfg: k}
	c.signers[k] = ts
	return ts, nil
}

// LoadKey reads an Apple .p8 file: a PKCS #8 PEM EC P-256 private key.
func LoadKey(path string) (*ecdsa.PrivateKey, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	blk, _ := pem.Decode(raw)
	if blk == nil {
		return nil, errors.New("apns: the key file holds no PEM block")
	}
	k, err := x509ParsePKCS8(blk.Bytes)
	if err != nil {
		return nil, err
	}
	return k, nil
}

// bearer returns the provider token, minting a new one when the current is older than
// TokenRefresh or force is set (and the current is older than a minute, so that a stream of 403s
// cannot make a new token per request).
func (t *tokenSource) bearer(now time.Time, force bool) (string, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	age := now.Sub(t.issued)
	if t.token != "" && age < TokenRefresh && !(force && age > time.Minute) {
		return t.token, nil
	}
	hdr, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": t.cfg.KeyID})
	cl, _ := json.Marshal(map[string]any{"iss": t.cfg.TeamID, "iat": now.Unix()})
	enc := base64.RawURLEncoding
	signing := enc.EncodeToString(hdr) + "." + enc.EncodeToString(cl)
	sum := sha256.Sum256([]byte(signing))
	r, s, err := ecdsa.Sign(rand.Reader, t.key, sum[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64) // r || s, 32 bytes each, big endian: JWS ES256, not ASN.1
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	t.token = signing + "." + enc.EncodeToString(sig)
	t.issued = now
	return t.token, nil
}

// Send posts n to APNs. A 403 ExpiredProviderToken is retried once with a new provider token.
func (c *Client) Send(ctx context.Context, n Notification) Result {
	host, ok := c.Hosts[n.Env]
	key, ok2 := c.Keys[n.Env]
	if !ok || !ok2 {
		return Result{Err: fmt.Errorf("apns: no host or key for environment %q", n.Env)}
	}
	ts, err := c.source(key)
	if err != nil {
		return Result{Err: err}
	}
	res := c.once(ctx, host, ts, n, false)
	if res.Status == http.StatusForbidden && res.Reason == "ExpiredProviderToken" {
		res = c.once(ctx, host, ts, n, true)
	}
	return res
}

func (c *Client) once(ctx context.Context, host string, ts *tokenSource, n Notification, force bool) Result {
	bearer, err := ts.bearer(c.now(), force)
	if err != nil {
		return Result{Err: err}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, host+"/3/device/"+n.Token, bytes.NewReader(n.Payload))
	if err != nil {
		return Result{Err: err}
	}
	h := req.Header
	h.Set("authorization", "bearer "+bearer)
	h.Set("apns-push-type", n.PushType)
	h.Set("apns-topic", n.Topic)
	h.Set("apns-priority", strconv.Itoa(n.Priority))
	if n.CollapseID != "" {
		h.Set("apns-collapse-id", n.CollapseID)
	}
	exp := "0"
	if !n.Expiration.IsZero() {
		exp = strconv.FormatInt(n.Expiration.Unix(), 10)
	}
	h.Set("apns-expiration", exp)
	h.Set("content-type", "application/json")
	resp, err := c.HTTP.Do(req)
	if err != nil {
		// A *url.Error names the request's URL, whose path is the device token: keep only its
		// cause, so that no log or answer that shows the error shows the token.
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return Result{Err: err}
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<10))
	res := Result{Status: resp.StatusCode, ApnsID: resp.Header.Get("apns-id")}
	if resp.StatusCode != http.StatusOK && len(body) > 0 {
		var e struct {
			Reason    string `json:"reason"`
			Timestamp int64  `json:"timestamp"`
		}
		if json.Unmarshal(body, &e) == nil {
			res.Reason, res.Timestamp = e.Reason, e.Timestamp
		}
	}
	return res
}
