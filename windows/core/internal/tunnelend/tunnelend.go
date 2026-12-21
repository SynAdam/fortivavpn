// Package tunnelend keeps how each tunnel of the desktop service ended,
// until the app has filed it.
//
// The app files a session's end when the tunnel's status reaches it
// (lib/services/vpn_service.dart). The tunnel runs in the service, apart
// from the app: on Windows, closing the window quits the app and leaves the
// tunnel up, and on macOS the daemon's tunnel outlives the app the same way.
// A tunnel that ended while no app ran, at a shut down, a sign-out, an
// update or a crash of the service, got no end row, and its session read
// no time online after the window closed.
//
// So the service keeps the run while the tunnel is up and its end when it
// stops: when it ended, how long it ran and why. The app asks for the ends
// at its next launch ("tunnelEnds"), files each one it did not see itself,
// and says so ("tunnelEndsFiled"), as Android's tunnel process does for its
// app (android/.../service/TunnelEnds.kt). One file holds it all, and only
// the service writes it.
//
// A run is known by when it came up (Unix ms), and so is its end. A service
// that died with the tunnel up never ended its run, so the next start of the
// service turns it into its end, at its last sign of life ([Run.AliveMs]).
package tunnelend

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"sync"
	"time"
)

// File is the store's file name, in the service's own folder.
const File = "tunnel-ends.json"

// Limit is the most ends kept: the newest ones.
const Limit = 10

// AliveEvery is how often a run notes it is still up ([Store.Tick]).
const AliveEvery = time.Minute

// The words for why a tunnel ended that the app reads
// (lib/services/tunnel_ends.dart). The engine's own words (engine.Reason*)
// pass as they are.
const (
	// Killed is engine.ReasonKilled: the service stopped while the tunnel
	// was up. The app files it as a drop.
	Killed = "killed"
	// Restart is the word Android uses for a restart of the phone: here the
	// PC shut down or restarted with the tunnel up. No failure ended the
	// session, so the app files it as a disconnect.
	Restart = "phone_restart"
	// Update: the app was updated, which stops the service. Filed as a
	// disconnect too.
	Update = "app_update"
)

// Run is a tunnel that is up, or was until the service died.
type Run struct {
	// ID is when it came up, in Unix ms.
	ID int64 `json:"id"`
	// AliveMs is when the service last noted it up.
	AliveMs int64 `json:"alive_ms"`
	// Core is the version of the service that ran it.
	Core string `json:"core"`
}

// End is a tunnel that ended: [End.ID] is when it came up, EndedMs when it
// ended (Unix ms), RanS how long it ran and Reason why, "" when the app
// stopped it or nothing said why. Settled is whether a start of the service
// has looked at it since ([settle]).
type End struct {
	ID      int64  `json:"id"`
	EndedMs int64  `json:"ended_ms"`
	RanS    int64  `json:"ran_s"`
	Reason  string `json:"reason"`
	Core    string `json:"core"`
	Settled bool   `json:"settled,omitempty"`
}

// Channel is the end as the app's channel takes it: an id, two numbers and
// a word (TunnelEnd.fromChannel).
func (e End) Channel() map[string]any {
	return map[string]any{
		"id":       strconv.FormatInt(e.ID, 10),
		"ended_ms": e.EndedMs,
		"ran_s":    e.RanS,
		"reason":   e.Reason,
	}
}

type kept struct {
	Run  *Run  `json:"run,omitempty"`
	Ends []End `json:"ends"`
}

// Store is the service's record of runs and ends. It is safe for concurrent
// use.
type Store struct {
	path    string
	version string
	now     func() time.Time
	logf    func(format string, args ...any)

	mu   sync.Mutex
	run  *Run
	ends []End
}

// Open reads the store at path for the service of version. What the last
// service left is settled first ([settle]), with boot the time the system
// last started. A file that cannot be read starts empty. logf takes a line
// for each write that fails.
func Open(path, version string, boot time.Time, logf func(format string, args ...any)) *Store {
	return open(path, version, boot, time.Now, logf)
}

func open(path, version string, boot time.Time, now func() time.Time, logf func(format string, args ...any)) *Store {
	if logf == nil {
		logf = func(string, ...any) {}
	}
	s := &Store{path: path, version: version, now: now, logf: logf}
	var k kept
	if raw, err := os.ReadFile(path); err == nil {
		if err := json.Unmarshal(raw, &k); err != nil {
			logf("[ends] %s could not be read, starting empty: %v", filepath.Base(path), err)
			k = kept{}
		}
	}
	s.ends = settle(k, version, boot.UnixMilli())
	s.mu.Lock()
	s.write()
	s.mu.Unlock()
	return s
}

// settle is what a start of the service keeps from what the last one left.
// A run still kept is from a service that died with the tunnel up, and
// becomes its end at its last sign of life. A stop of the service the app
// files as a drop ([Killed]) gets a truer word when it can: [Update] when
// the service that kept it was of another version, because an update's
// installer stops the service and starts the new one, and [Restart] when
// it came before the system last started, because nothing else starts a
// stopped service again. A service killed and not started again before
// the next restart or update reads as ended by it.
//
// Each end is settled once, by the first start after it. An end the app
// has not filed by a later update or restart keeps its word.
func settle(k kept, version string, bootMs int64) []End {
	ends := k.Ends
	if r := k.Run; r != nil {
		ends = append(ends, End{ID: r.ID, EndedMs: r.AliveMs, RanS: ranS(r.ID, r.AliveMs), Reason: Killed, Core: r.Core})
	}
	out := make([]End, 0, len(ends))
	for _, e := range ends {
		if !e.Settled && e.Reason == Killed {
			switch {
			case e.Core != version:
				e.Reason = Update
			case e.EndedMs < bootMs:
				e.Reason = Restart
			}
		}
		e.Settled = true
		out = append(out, e)
	}
	return pruned(out)
}

// Up keeps the run of a tunnel that just came up.
func (s *Store) Up() {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now().UnixMilli()
	s.run = &Run{ID: now, AliveMs: now, Core: s.version}
	s.write()
}

// Ended makes the kept run its end, for reason. Nothing when no run is
// kept, as for a start that never came up.
func (s *Store) Ended(reason string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	r := s.run
	if r == nil {
		return
	}
	now := s.now().UnixMilli()
	s.ends = pruned(append(s.ends, End{ID: r.ID, EndedMs: now, RanS: ranS(r.ID, now), Reason: reason, Core: r.Core}))
	s.run = nil
	s.write()
}

// Replaced drops the kept run with no end: a connect from the app replaced
// it, and the app files its end itself.
func (s *Store) Replaced() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.run == nil {
		return
	}
	s.run = nil
	s.write()
}

// Unfiled is the ends the app has not filed, oldest first, as its channel
// takes them. The run that is up is no end.
func (s *Store) Unfiled() []map[string]any {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]map[string]any, 0, len(s.ends))
	for _, e := range s.ends {
		out = append(out, e.Channel())
	}
	return out
}

// Filed forgets the ends of ids: the app has filed or seen them.
func (s *Store) Filed(ids []string) {
	if len(ids) == 0 {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	n := len(s.ends)
	s.ends = slices.DeleteFunc(s.ends, func(e End) bool {
		return slices.Contains(ids, strconv.FormatInt(e.ID, 10))
	})
	if len(s.ends) != n {
		s.write()
	}
}

// Tick notes the kept run is still up every [AliveEvery] until done
// closes, so a service that dies with the tunnel up leaves its end at most
// that much early.
func (s *Store) Tick(done <-chan struct{}) {
	t := time.NewTicker(AliveEvery)
	defer t.Stop()
	for {
		select {
		case <-done:
			return
		case <-t.C:
			s.alive()
		}
	}
}

func (s *Store) alive() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.run == nil {
		return
	}
	s.run.AliveMs = s.now().UnixMilli()
	s.write()
}

// write replaces the file with what the store holds. The new file is
// synced before the rename, so a power cut leaves the old file or the new
// one, never an empty one. s.mu must be held.
func (s *Store) write() {
	if err := writeFile(s.path, kept{Run: s.run, Ends: s.ends}); err != nil {
		s.logf("[ends] %s was not written: %v", filepath.Base(s.path), err)
	}
}

func writeFile(path string, k kept) error {
	if k.Ends == nil {
		k.Ends = []End{}
	}
	raw, err := json.Marshal(k)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	tmp := path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	_, err = f.Write(raw)
	if err == nil {
		err = f.Sync()
	}
	err = errors.Join(err, f.Close())
	if err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, path)
}

func ranS(startMs, endMs int64) int64 {
	return max((endMs-startMs)/1000, 0)
}

// pruned is ends oldest first, one per run, the newest [Limit] of them.
func pruned(ends []End) []End {
	slices.SortStableFunc(ends, func(a, b End) int {
		switch {
		case a.EndedMs < b.EndedMs:
			return -1
		case a.EndedMs > b.EndedMs:
			return 1
		}
		return 0
	})
	out := make([]End, 0, len(ends))
	seen := make(map[int64]bool, len(ends))
	for i := len(ends) - 1; i >= 0 && len(out) < Limit; i-- {
		if seen[ends[i].ID] {
			continue
		}
		seen[ends[i].ID] = true
		out = append(out, ends[i])
	}
	slices.Reverse(out)
	return out
}
