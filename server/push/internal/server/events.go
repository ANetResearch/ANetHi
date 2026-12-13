package server

import (
	"context"
	"sync"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/events"
)

// The hub's mailbox event sink (connectivity v2 section 3.1.9, design 18 section 5.2): the hub
// tells the relay of every queued row at once, with the recipient's AID only. When it runs, the
// mailbox watcher stays as the reconciliation that fills gaps (relay restarts, datagrams the hub
// dropped): it skips AIDs the sink reported since the watcher's previous step, so a row reported
// both ways wakes a device once.

// recentEvents remembers when the sink last reported each AID.
type recentEvents struct {
	mu   sync.Mutex
	last map[string]time.Time
}

func (r *recentEvents) note(aid string, at time.Time) {
	r.mu.Lock()
	if r.last == nil {
		r.last = map[string]time.Time{}
	}
	r.last[aid] = at
	r.mu.Unlock()
}

// since reports whether the sink reported aid at or after t.
func (r *recentEvents) since(aid string, t time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	at, ok := r.last[aid]
	return ok && !at.Before(t)
}

// prune forgets reports older than t.
func (r *recentEvents) prune(t time.Time) {
	r.mu.Lock()
	for k, at := range r.last {
		if at.Before(t) {
			delete(r.last, k)
		}
	}
	r.mu.Unlock()
}

// Why the previous step's start is the bound: the rows a step reads were committed after the
// previous step read the mailbox's end, which it did after it began; the hub sends a row's
// datagram after its commit. A report for one of those rows therefore arrives after the previous
// step began, and a report from before that time is about earlier rows, so it never hides a row
// whose own datagram was lost.

// RunEvents reads the hub's event sink from l until ctx ends, and wakes the devices of every
// AID it reports that has one registered. It returns when the socket is closed.
func (s *Server) RunEvents(ctx context.Context, l *events.Listener) error {
	s.health.mu.Lock()
	s.health.events = l
	s.health.mu.Unlock()
	defer func() {
		s.health.mu.Lock()
		s.health.events = nil
		s.health.mu.Unlock()
	}()
	// Without a watcher nothing else prunes the reports; an hour is far above any watch interval.
	go func() {
		t := time.NewTicker(time.Minute)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-t.C:
				s.recent.prune(s.Now().Add(-time.Hour))
			}
		}
	}()
	return l.Run(ctx, func(aid string) {
		has, err := s.Store.HasAID(ctx, aid)
		if err != nil {
			s.Log.Printf("mailbox event: device store: %v", err) // no AID, hashed or not, in the log
			return
		}
		if has {
			s.Notify(ctx, aid)
			// noted only once the wake is queued: a failed lookup leaves the row to the watcher
			s.recent.note(aid, s.Now())
		}
	})
}
