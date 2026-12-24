package server

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
)

// LiveActivityPush is what an internal caller asks the relay to send. The relay forwards the
// content_state as given: whoever calls this decides what Apple and the relay can read, so the
// caller sends states, never task content (design 18, section 5).
type LiveActivityPush struct {
	AID            string          `json:"aid"`
	RunID          string          `json:"run_id,omitempty"` // update, end
	Event          string          `json:"event"`            // update | end | start
	ContentState   json.RawMessage `json:"content_state"`
	StaleInS       int             `json:"stale_in_s,omitempty"`
	DismissInS     int             `json:"dismiss_in_s,omitempty"`
	Priority       int             `json:"priority,omitempty"` // 5 (default, free of budget) or 10
	AlertTitle     string          `json:"alert_title,omitempty"`
	AlertBody      string          `json:"alert_body,omitempty"`
	AttributesType string          `json:"attributes_type,omitempty"` // start
	Attributes     json.RawMessage `json:"attributes,omitempty"`      // start
	InputPushToken bool            `json:"input_push_token,omitempty"`
}

// ErrNoTarget means the AID has no Live Activity token (or no push-to-start token) to send to.
var ErrNoTarget = errors.New("no live activity token for this AID and run")

// SendLiveActivity sends one ActivityKit push. update and end go to the run's update token;
// start goes to the push-to-start token of every device of the AID that registered one.
func (s *Server) SendLiveActivity(ctx context.Context, p LiveActivityPush) error {
	prio := p.Priority
	if prio == 0 {
		prio = 5
	}
	if prio != 5 && prio != 10 {
		return errors.New("priority is 5 or 10")
	}
	payload, err := apns.LiveActivityPayload(apns.LiveActivity{
		Event: p.Event, ContentState: p.ContentState,
		StaleIn:    time.Duration(p.StaleInS) * time.Second,
		DismissIn:  time.Duration(p.DismissInS) * time.Second,
		AlertTitle: p.AlertTitle, AlertBody: p.AlertBody,
		AttributesType: p.AttributesType, Attributes: p.Attributes, InputPushToken: p.InputPushToken,
	}, s.Now())
	if err != nil {
		return err
	}
	topic := s.Cfg.Topic + ".push-type.liveactivity"
	base := apns.Notification{PushType: apns.TypeLiveActivity, Topic: topic, Priority: prio,
		Payload: payload, Expiration: s.Now().Add(15 * time.Minute)}
	if p.Event == "start" {
		devs, err := s.Store.Devices(ctx, p.AID)
		if err != nil {
			return err
		}
		sent := 0
		for _, d := range devs {
			if d.LAStartToken == "" {
				continue
			}
			n := base
			n.Env, n.Token = d.Env, d.LAStartToken
			s.deliver(ctx, p.AID, n, nil)
			sent++
		}
		if sent == 0 {
			return ErrNoTarget
		}
		return nil
	}
	la, ok, err := s.Store.LiveActivity(ctx, p.AID, p.RunID)
	if err != nil {
		return err
	}
	if !ok {
		return ErrNoTarget
	}
	n := base
	n.Env, n.Token = la.Env, la.Token
	res := s.deliver(ctx, p.AID, n, func() { _ = s.Store.DeleteLiveActivity(ctx, p.AID, p.RunID) })
	if !res.OK() {
		if res.Err != nil {
			return res.Err
		}
		return errors.New("apns refused: " + res.Reason)
	}
	if p.Event == "end" {
		_ = s.Store.DeleteLiveActivity(ctx, p.AID, p.RunID)
	}
	return nil
}

// AdminHandler serves the internal sender and the full health (GET /internal/v1/health). It has
// no authentication of its own: it is meant for a Unix socket whose file mode is the access
// control.
func (s *Server) AdminHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /internal/v1/health", s.hAdminHealth)
	mux.HandleFunc("POST /internal/v1/live-activity", func(w http.ResponseWriter, r *http.Request) {
		var p LiveActivityPush
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&p); err != nil {
			writeErr(w, http.StatusBadRequest, "bad_body", err.Error())
			return
		}
		if p.AID == "" || (p.Event != "start" && !runIDRe.MatchString(p.RunID)) {
			writeErr(w, http.StatusBadRequest, "bad_request", "aid is required; update and end need run_id")
			return
		}
		switch err := s.SendLiveActivity(r.Context(), p); {
		case err == nil:
			writeJSON(w, http.StatusOK, map[string]any{"ok": true})
		case errors.Is(err, ErrNoTarget):
			writeErr(w, http.StatusNotFound, "no_target", err.Error())
		default:
			writeErr(w, http.StatusBadGateway, "send_failed", err.Error())
		}
	})
	return mux
}
