package engine

import (
	"encoding/json"
	"strings"
	"time"

	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// TunnelStats is Stats for a read that is not the app's heartbeat.
func (e *Engine) TunnelStats() map[string]any { return e.Stats(false) }

// KeeperStats is Stats(true) for the desktop service's own heartbeat while
// the app is closed (internal/keeper). It is not the app asking, so the
// time the app last asked stays as it was (AppAsked).
func (e *Engine) KeeperStats() map[string]any { return e.stats(true, false) }

// AppAsked is when the app last asked for the counters through Stats, or
// when the tunnel came up if it has not asked since. It returns false when
// no tunnel is up.
func (e *Engine) AppAsked() (time.Time, bool) {
	run := e.running()
	if run.inst == nil || run.watch == nil {
		return time.Time{}, false
	}
	return run.watch.asked(), true
}

// Stats is the tunnelStats call of the app's channel, as Android answers
// it: the bytes the doors carried since the previous call, and, when the
// tunnel holds several doors, the position of the one in use and what the
// group knows about each. With the backend's session readings on, a beat
// (the app's heartbeat asking) also carries the session block, which starts
// the next interval (session.go). A beat also carries the counts of the
// tunnel's own checks since the last beat, when any fetched (self_check,
// SelfCheck). It returns nil when no tunnel is up.
func (e *Engine) Stats(beat bool) map[string]any { return e.stats(beat, true) }

// stats is Stats; fromApp says the app asked, which the tunnel's own check
// and the desktop service's keeper wait for.
func (e *Engine) stats(beat, fromApp bool) map[string]any {
	run := e.running()
	if run.inst == nil {
		return nil
	}
	if fromApp {
		// The app is here: the tunnel's own check waits (SelfCheck).
		run.watch.noteApp()
	}
	out := map[string]any{}
	if run.session != nil {
		up, down, block := run.session.report(beat)
		out["bytes_up"], out["bytes_down"] = up, down
		if block != nil {
			out["session"] = block
		}
	} else if up, down, ok := proxyTraffic(run.inst.GetFeature(stats.ManagerType()), run.tally); ok {
		out["bytes_up"], out["bytes_down"] = up, down
	} else {
		// No reading is not zero bytes: a beat that says the tunnel carried
		// nothing is a finding, and must not be made out of a missing count.
		out["bytes_up"], out["bytes_down"] = nil, nil
	}
	if beat {
		// The tunnel's own checks since the last heartbeat, when any
		// fetched (SelfCheck).
		if block := run.watch.beat(); block != nil {
			out["self_check"] = block
		}
	}
	if len(run.doors) > 1 {
		// What each door carried since the tunnel started, whoever read
		// the counters (byteTally), for the report's in_use_down.
		carried := run.tally.total(run.inst.GetFeature(stats.ManagerType()))
		if index, report, ok := doorStatus(run.moveBack, carried); ok {
			out["door_index"] = index
			out["door_status"] = report
		}
	}
	// The app takes these off for what came down since the tunnel came up
	// (verify_bytes, VpnService). It never sends them on.
	out["down_before_up"] = run.downBeforeUp
	if e.opts.Binder != nil {
		if network := e.opts.Binder.Network(); network != "" {
			out["network"] = network
		}
	}
	return out
}

// DoorIndex is the position of the door new connections go through, in the
// list of the connect request: 0 is its link, 1 its first alternate. The
// group moves between its doors by itself. It returns false when no tunnel
// is up or the tunnel holds one door. Unlike Stats it leaves the byte
// counters alone, so it can be read at any time.
func (e *Engine) DoorIndex() (int, bool) {
	run := e.running()
	if run.inst == nil || len(run.doors) < 2 {
		return 0, false
	}
	for _, group := range autoselect.Statuses() {
		if group.Tag == config.ProxyTag {
			return config.MemberIndex(group.Selected)
		}
	}
	return 0, false
}

// proxyTraffic reads and resets the byte counters of every door, and sums
// them (doorTraffic).
func proxyTraffic(feature any, tally *byteTally) (up, down int64, ok bool) {
	doors, ok := doorTraffic(feature, tally)
	if !ok {
		return 0, 0, false
	}
	for _, b := range doors {
		up += b.up
		down += b.down
	}
	return up, down, true
}

// doorReport is the door group as the app reports it, the same shape
// Android sends (V2RayServiceManager.doorReport): the group's recent moves
// between doors with the reason and time of each, and each door's
// measurements now. Doors are named by their position in the list the app
// sent, so the app never needs to know how the core spells their tags.
type doorReport struct {
	State       string       `json:"state"`
	SwitchCount int          `json:"switch_count"`
	Switches    []doorSwitch `json:"switches"`
	Doors       []doorFacts  `json:"doors"`
	// MoveBacks counts the moves back to our own doors, when the group
	// holds some behind a community link (moveback.go).
	MoveBacks *int `json:"move_backs,omitempty"`
	// InUseDown is what the door in use carried down since the tunnel
	// started. The app makes a door the group moved to the first one to
	// try only once it carried data, and reads this, never sends it on.
	InUseDown int64 `json:"in_use_down"`
}

type doorSwitch struct {
	From   *int   `json:"from"`
	To     *int   `json:"to"`
	Reason string `json:"reason"`
	At     int64  `json:"at"`
}

type doorFacts struct {
	Index       int     `json:"index"`
	State       string  `json:"state"`
	DelayMs     int64   `json:"delay_ms"`
	JitterMs    int64   `json:"jitter_ms"`
	FailRatio   float64 `json:"fail_ratio"`
	Score       float64 `json:"score"`
	PenaltyMs   int64   `json:"penalty_ms"`
	Connections int     `json:"connections"`
	LastError   string  `json:"last_error,omitempty"`
}

// doorStatus returns the position of the door new connections go through
// and the group's report as JSON, or false when there is no group. The
// tunnel's move back, when it has one, notes the moves it reads. carried
// is each door's bytes since the tunnel started (byteTally.total).
func doorStatus(back *moveBack, carried map[int]doorBytes) (int, string, bool) {
	for _, group := range autoselect.Statuses() {
		if group.Tag != config.ProxyTag {
			continue
		}
		selected, ok := config.MemberIndex(group.Selected)
		if !ok {
			return 0, "", false
		}
		report := doorReport{
			State: group.State, SwitchCount: group.Switches, Switches: []doorSwitch{}, Doors: []doorFacts{},
			InUseDown: carried[selected].down,
		}
		if back != nil {
			back.observe(group)
			n := back.moveBacks()
			report.MoveBacks = &n
		}
		for _, ev := range group.Events {
			report.Switches = append(report.Switches, doorSwitch{
				From: position(ev.From), To: position(ev.To), Reason: ev.Reason, At: ev.AtMs,
			})
		}
		for _, m := range group.Members {
			index, ok := config.MemberIndex(m.Tag)
			if !ok {
				continue
			}
			report.Doors = append(report.Doors, doorFacts{
				Index: index, State: m.State, DelayMs: m.DelayMs, JitterMs: m.JitterMs,
				FailRatio: m.FailRatio, Score: m.Score, PenaltyMs: m.PenaltyMs,
				Connections: m.Connections, LastError: strings.TrimSpace(m.LastError),
			})
		}
		raw, err := json.Marshal(report)
		if err != nil {
			return 0, "", false
		}
		return selected, string(raw), true
	}
	return 0, "", false
}

func position(tag string) *int {
	if i, ok := config.MemberIndex(tag); ok {
		return &i
	}
	return nil
}
