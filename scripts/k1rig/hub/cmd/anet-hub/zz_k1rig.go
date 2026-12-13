//go:build k1rig

package main

// The K1 rig build (tag k1rig, never a release):
//   - ANET_RIG_HOSTS="h1.k1.test=127.0.0.1:18401,h2.k1.test=127.0.0.1:18402"
//     sends this hub's requests for https://<name> (and wss://) to the
//     local port over plain HTTP, so that two local hubs reach each other
//     at the https API names a roster requires;
//   - the hub record lists a token key derived from the hub AID, because a
//     hub without a token key publishes no record.

import (
	"crypto/sha256"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/ANetResearch/ANetCore/fedroster"
	"github.com/ANetResearch/ANetCore/peertoken"
)

type rigTransport struct {
	hosts map[string]string
	base  http.RoundTripper
}

func (t rigTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	host := strings.TrimSuffix(strings.ToLower(req.URL.Host), ":443")
	if to, ok := t.hosts[host]; ok && (req.URL.Scheme == "https" || req.URL.Scheme == "wss") {
		r2 := req.Clone(req.Context())
		r2.URL.Scheme, r2.URL.Host = "http", to
		r2.Host = host
		return t.base.RoundTrip(r2)
	}
	return t.base.RoundTrip(req)
}

func init() {
	hosts := map[string]string{}
	for _, kv := range strings.Split(os.Getenv("ANET_RIG_HOSTS"), ",") {
		if name, to, ok := strings.Cut(strings.TrimSpace(kv), "="); ok {
			hosts[strings.ToLower(name)] = to
		}
	}
	if len(hosts) > 0 {
		http.DefaultTransport = rigTransport{hosts: hosts, base: http.DefaultTransport}
	}
	registerMount(mount{name: "k1rig", wire: func(d *hubDeps) (func() error, error) {
		master := sha256.Sum256([]byte("k1rig token key " + d.hubID.AID))
		d.srv0.SetRecordTokens(func(now time.Time) []fedroster.TokenKey {
			kid := peertoken.KID(uint64(now.UnixMilli()))
			k, err := peertoken.DeriveKey(master[:], kid)
			if err != nil {
				return nil
			}
			return []fedroster.TokenKey{{KID: kid, Pub: k.Public()}}
		})
		return nil, nil
	}})
}
