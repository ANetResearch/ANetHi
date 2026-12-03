// Package tap carries hubdb.Source over a Unix socket, so that the process that can read the
// hub's data directory (a sandboxed, networkless helper running as the hub's user) and the
// process that talks to APNs (anet-push, a different user) never share a file permission.
//
// The helper answers three GET requests and returns ids and AIDs only.
package tap

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strconv"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
)

// Handler serves src.
func Handler(src hubdb.Source) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/check", func(w http.ResponseWriter, r *http.Request) {
		if err := src.Check(r.Context()); err != nil {
			status := http.StatusInternalServerError
			if errors.Is(err, hubdb.ErrSchema) {
				status = http.StatusConflict
			}
			http.Error(w, err.Error(), status)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	mux.HandleFunc("GET /v1/max", func(w http.ResponseWriter, r *http.Request) {
		n, err := src.MaxID(r.Context())
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		json.NewEncoder(w).Encode(map[string]int64{"max": n})
	})
	mux.HandleFunc("GET /v1/since", func(w http.ResponseWriter, r *http.Request) {
		after, err1 := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
		limit, err2 := strconv.Atoi(r.URL.Query().Get("limit"))
		if err1 != nil || err2 != nil {
			http.Error(w, "after and limit are integers", http.StatusBadRequest)
			return
		}
		evs, err := src.Since(r.Context(), after, limit)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		if evs == nil {
			evs = []hubdb.Event{}
		}
		json.NewEncoder(w).Encode(evs)
	})
	return mux
}

// Client is a hubdb.Source that asks a tap at a Unix socket.
type Client struct {
	http *http.Client
}

// NewClient returns a client for the socket at path.
func NewClient(path string) *Client {
	return &Client{http: &http.Client{
		Timeout: 10 * time.Second,
		Transport: &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			var d net.Dialer
			return d.DialContext(ctx, "unix", path)
		}},
	}}
}

func (c *Client) get(ctx context.Context, path string) ([]byte, int, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "http://tap"+path, nil)
	if err != nil {
		return nil, 0, err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, 0, err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	return b, resp.StatusCode, err
}

// Check implements hubdb.Source.
func (c *Client) Check(ctx context.Context) error {
	b, st, err := c.get(ctx, "/v1/check")
	switch {
	case err != nil:
		return err
	case st == http.StatusNoContent:
		return nil
	case st == http.StatusConflict:
		return fmt.Errorf("%w: %s", hubdb.ErrSchema, string(b))
	}
	return fmt.Errorf("tap: check answered %d: %s", st, string(b))
}

// MaxID implements hubdb.Source.
func (c *Client) MaxID(ctx context.Context) (int64, error) {
	b, st, err := c.get(ctx, "/v1/max")
	if err != nil {
		return 0, err
	}
	var v struct{ Max int64 }
	if st != http.StatusOK || json.Unmarshal(b, &v) != nil {
		return 0, fmt.Errorf("tap: max answered %d", st)
	}
	return v.Max, nil
}

// Since implements hubdb.Source.
func (c *Client) Since(ctx context.Context, after int64, limit int) ([]hubdb.Event, error) {
	b, st, err := c.get(ctx, fmt.Sprintf("/v1/since?after=%d&limit=%d", after, limit))
	if err != nil {
		return nil, err
	}
	var evs []hubdb.Event
	if st != http.StatusOK || json.Unmarshal(b, &evs) != nil {
		return nil, fmt.Errorf("tap: since answered %d", st)
	}
	return evs, nil
}
