package server

import (
	"context"
	"sync"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/store"
)

// collapse identifiers: a second wake or alert replaces one APNs still holds.
const (
	collapseWake  = "anet-wake"
	collapseAlert = "anet-new"
)

// dispatcher turns "mail arrived for aid" into at most one push per device per interval. The
// first event sends at once; events inside the interval set one trailing send for its end, so a
// burst costs two pushes and a message is never left without a wake behind it. A ring (ring.go)
// that APNs accepts counts as the device's latest push and cancels its trailing send; a ring
// that APNs does not accept leaves the device's wakes as they were.
type dispatcher struct {
	s   *Server
	sem chan struct{}
	ctx context.Context

	mu    sync.Mutex
	state map[string]*devState // aid + "/" + token
}

type devState struct {
	last  time.Time
	timer *time.Timer

	// Rings in flight (ring.go). While one is on its way, last holds the ring's time and the
	// trailing send is stopped, so no silent push can follow the ring and displace it. When the
	// last of them ends without an accepted ring, last goes back to before and the wake the
	// stopped trailing send stood for is sent after all.
	rings      int       // ring pushes in flight
	ringBefore time.Time // last before the first of them
	ringHeld   bool      // a trailing send was stopped for them
	ringOK     bool      // one of them was accepted
	lastByRing bool      // last was set by a ring, not by a push sent since
}

func newDispatcher(s *Server) *dispatcher {
	return &dispatcher{s: s, sem: make(chan struct{}, s.Cfg.MaxInflight), ctx: context.Background(),
		state: map[string]*devState{}}
}

// SetContext sets the context pushes run under; call before Notify. Cancel stops retries.
func (s *Server) SetContext(ctx context.Context) { s.disp.ctx = ctx }

// Notify is called for every mail that arrives for aid.
func (s *Server) Notify(ctx context.Context, aid string) {
	devs, err := s.Store.Devices(ctx, aid)
	if err != nil {
		s.Log.Printf("notify %s: %v", Hash(aid), err)
		return
	}
	for _, d := range devs {
		if d.Alert || d.Wake {
			s.disp.notify(d)
		}
	}
}

func (d *dispatcher) interval(dev store.Device) time.Duration {
	if dev.Alert {
		return d.s.Cfg.AlertInterval
	}
	return d.s.Cfg.WakeInterval
}

func (d *dispatcher) notify(dev store.Device) {
	key := dev.AID + "/" + dev.Token
	now := d.s.Now()
	d.mu.Lock()
	defer d.mu.Unlock()
	st := d.state[key]
	if st == nil {
		st = &devState{}
		d.state[key] = st
	}
	if st.timer != nil {
		return // a trailing send is already due
	}
	wait := d.interval(dev) - now.Sub(st.last)
	if wait <= 0 {
		st.last, st.lastByRing = now, false
		go d.push(dev)
		return
	}
	var t *time.Timer
	t = time.AfterFunc(wait, func() {
		d.mu.Lock()
		if st.timer != t { // cancelled meanwhile: a ring took its place, or the AID unregistered
			d.mu.Unlock()
			return
		}
		st.timer = nil
		st.last, st.lastByRing = d.s.Now(), false
		d.mu.Unlock()
		// The device may have moved, re-registered or gone: send to what is stored now.
		devs, err := d.s.Store.Devices(d.ctx, dev.AID)
		if err != nil {
			return
		}
		for _, cur := range devs {
			if cur.Token == dev.Token {
				d.push(cur)
			}
		}
	})
	st.timer = t
}

// forget drops the timers of aid (unregister).
func (d *dispatcher) forget(aid string) {
	d.mu.Lock()
	defer d.mu.Unlock()
	for k, st := range d.state {
		if len(k) > len(aid) && k[:len(aid)] == aid && k[len(aid)] == '/' {
			if st.timer != nil {
				st.timer.Stop()
				st.timer = nil
			}
			delete(d.state, k)
		}
	}
}

// push builds the notification for dev and sends it with retries.
func (d *dispatcher) push(dev store.Device) {
	n := apns.Notification{Env: dev.Env, Token: dev.Token, Topic: d.s.Cfg.Topic}
	if dev.Alert {
		payload := apns.AlertPayload()
		if dev.Wake {
			payload = apns.AlertWakePayload() // both topics: one visible push that also wakes the app
		}
		n.PushType, n.Priority, n.CollapseID, n.Payload = apns.TypeAlert, 10, collapseAlert, payload
		n.Expiration = d.s.Now().Add(d.s.Cfg.WakeTTL)
	} else {
		n.PushType, n.Priority, n.CollapseID, n.Payload = apns.TypeBackground, 5, collapseWake, apns.WakePayload()
		n.Expiration = d.s.Now().Add(d.s.Cfg.WakeTTL)
	}
	d.s.deliver(d.ctx, dev.AID, n, nil)
}

// deliver sends n, retrying a 429 or 5xx with back-off. onDead runs when APNs says the token is
// gone; the token is deleted either way.
func (s *Server) deliver(ctx context.Context, aid string, n apns.Notification, onDead func()) apns.Result {
	select {
	case s.disp.sem <- struct{}{}:
		defer func() { <-s.disp.sem }()
	case <-ctx.Done():
		return apns.Result{Err: ctx.Err()}
	}
	delay := s.Cfg.RetryBase
	var res apns.Result
	for attempt := 0; attempt < 3; attempt++ {
		res = s.APNs.Send(ctx, n)
		s.health.apnsResult(res, s.Now())
		switch {
		case res.OK():
			s.health.sent.Add(1)
			return res
		case res.Dead():
			s.health.dead.Add(1)
			if err := s.Store.DeleteToken(ctx, n.Token); err != nil {
				s.Log.Printf("delete token %s: %v", Hash(n.Token), err)
			}
			if err := s.Rings.DeleteToken(ctx, n.Token); err != nil {
				s.Log.Printf("delete the rings of token %s: %v", Hash(n.Token), err)
			}
			if onDead != nil {
				onDead()
			}
			s.Log.Printf("apns %d %s: token %s of %s removed", res.Status, res.Reason, Hash(n.Token), Hash(aid))
			return res
		case res.Retryable():
			select {
			case <-time.After(delay):
			case <-ctx.Done():
				return res
			}
			delay *= 4
		default:
			s.health.dropped.Add(1)
			s.Log.Printf("apns %d %s: dropped a %s push for %s", res.Status, res.Reason, n.PushType, Hash(aid))
			return res
		}
	}
	s.health.dropped.Add(1)
	if res.Err != nil {
		s.Log.Printf("apns unreachable (%v): dropped a %s push for %s", res.Err, n.PushType, Hash(aid))
	} else {
		s.Log.Printf("apns %d %s after retries: dropped a %s push for %s", res.Status, res.Reason, n.PushType, Hash(aid))
	}
	return res
}
