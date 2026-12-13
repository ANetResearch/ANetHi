package server

import (
	"context"
	"errors"
	"strconv"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
)

const metaCursor = "hub_cursor"

// recheckSchema is how often the schema is verified again while running: a hub upgraded under
// the relay must stop it reading, not feed it garbage.
const recheckSchema = time.Minute

// CheckSource verifies the hub schema once; main calls it at start and exits on ErrSchema.
func (s *Server) CheckSource(ctx context.Context) error {
	if s.Source == nil {
		return nil
	}
	return s.Source.Check(ctx)
}

// RunWatcher follows the hub mailbox until ctx ends. It starts at the hub's current end, not at
// the beginning: mail that was waiting before the relay existed gets no wake.
func (s *Server) RunWatcher(ctx context.Context) {
	if s.Source == nil {
		return
	}
	cursor, ok := s.loadCursor(ctx)
	var lastCheck, prevStep, skipSince time.Time
	refused := false
	t := time.NewTicker(s.Cfg.WatchInterval)
	defer t.Stop()
	for {
		now := s.Now()
		if refused || now.Sub(lastCheck) >= recheckSchema {
			lastCheck = now
			if err := s.Source.Check(ctx); err != nil {
				if errors.Is(err, hubdb.ErrSchema) {
					if !refused {
						s.Log.Printf("watcher stopped: %v", err)
					}
					refused = true
					s.health.setWatcher("schema-refused", err.Error(), now)
				} else {
					s.health.setWatcher("error", "hub.db: "+err.Error(), now)
				}
				goto wait
			}
			refused = false
		}
		// Rows the event sink reported since the previous step already woke their devices.
		skipSince = prevStep
		prevStep = now
		if err := s.step(ctx, &cursor, &ok, skipSince); err != nil {
			s.Log.Printf("watcher: %v", err)
			s.health.setWatcher("error", err.Error(), now)
		} else {
			s.health.setWatcher("ok", "", now)
		}
	wait:
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func (s *Server) loadCursor(ctx context.Context) (int64, bool) {
	v, ok, err := s.Store.Meta(ctx, metaCursor)
	if err != nil || !ok {
		return 0, false
	}
	n, err := strconv.ParseInt(v, 10, 64)
	return n, err == nil
}

func (s *Server) saveCursor(ctx context.Context, n int64) {
	if err := s.Store.SetMeta(ctx, metaCursor, strconv.FormatInt(n, 10)); err != nil {
		s.Log.Printf("watcher: saving the cursor: %v", err)
	}
	s.health.mu.Lock()
	s.health.cursor = n
	s.health.mu.Unlock()
}

// step reads everything above the cursor once and notifies the AIDs it finds, except those the
// hub's event sink reported at or after skipSince (zero: none skipped).
func (s *Server) step(ctx context.Context, cursor *int64, have *bool, skipSince time.Time) error {
	if !skipSince.IsZero() {
		defer s.recent.prune(skipSince)
	}
	max, err := s.Source.MaxID(ctx)
	if err != nil {
		return err
	}
	if !*have {
		*cursor, *have = max, true
		s.saveCursor(ctx, max)
		return nil
	}
	if max < *cursor { // the hub's database was restored from an older copy
		s.Log.Printf("watcher: hub mailbox id went back (%d to %d); following it", *cursor, max)
		*cursor = max
		s.saveCursor(ctx, max)
		return nil
	}
	for max > *cursor {
		evs, err := s.Source.Since(ctx, *cursor, 500)
		if err != nil {
			return err
		}
		if len(evs) == 0 { // everything above the cursor was acked or expired already
			*cursor = max
			break
		}
		seen := map[string]bool{}
		for _, e := range evs {
			if seen[e.AID] {
				continue
			}
			seen[e.AID] = true
			if !skipSince.IsZero() && s.recent.since(e.AID, skipSince) {
				continue
			}
			has, err := s.Store.HasAID(ctx, e.AID)
			if err != nil {
				return err
			}
			if has {
				s.Notify(ctx, e.AID)
			}
		}
		*cursor = evs[len(evs)-1].ID
	}
	s.saveCursor(ctx, *cursor)
	return nil
}
