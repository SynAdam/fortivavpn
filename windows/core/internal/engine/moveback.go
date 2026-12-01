package engine

import (
	"sort"
	"sync"
	"time"

	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The move back to our servers, while the tunnel runs on a community link
// with some of our own doors held behind it (config.Request.OwnDoors). It
// does what Android's tunnel process does (service/MoveBack.kt).
//
// The group ranks every other door behind ours (config.OwnFirstPenalty), so
// it moves new connections to one of our doors as soon as that door answers
// its probes, with no drop: connections already open stay where they are
// until they close. On its own the group measures a dead door again only
// after minutes. With the backend's interval, this asks it to measure them
// all again now (autoselect.KickAll), every interval but never sooner than
// the group's idle time after the last ask (see decideCheck). That also lets
// it move at once rather than after its usual wait between moves.
//
// It counts the moves back, which the door report carries to the app
// (move_backs) and the app to the backend in its heartbeat, so the ones made
// while the app was away are counted too.
//
// After a move from one of our doors back to a community link because ours
// failed, it holds off for a while before the next check: a door that
// answers probes and then fails real traffic would otherwise move the PC to
// and fro. The hold starts at one interval and doubles after each such
// move, up to the group's own longest wait for a dead door.

const (
	// moveBackMaxHold is the longest hold: the group's own longest wait for
	// a dead door.
	moveBackMaxHold = 10 * time.Minute
	// groupIdleAfter is how long the group goes without a new connection
	// before it counts as idle: the core's default (defaultIdleAfter in
	// android/core/patches/xray-autoselect.patch), which the config does not
	// change. The group sets the idle flag on its own tick, every half
	// second, hence groupIdleMargin.
	groupIdleAfter  = 3 * time.Minute
	groupIdleMargin = 5 * time.Second
)

// groupMove is one move of the group, by door position. A nil position is a
// tag that is not a door's, such as the group's first pick, which left none.
type groupMove struct {
	from, to *int
	reason   string
	atMs     int64
}

// moveBackState is what the move back has seen. Times are Unix
// milliseconds, the clock the group stamps its moves with.
type moveBackState struct {
	seenUntil   int64
	moveBacks   int
	holdUntil   int64
	holdMs      int64
	lastCheckAt int64 // when this last asked the group to check, or 0
}

// observeMoves returns st after moves, the group's recent moves, oldest
// first: each move from a door not in own to one in it counts once, and a
// move from one of ours to another door because ours failed starts or
// doubles the hold. Moves at or before st.seenUntil were seen already.
func observeMoves(st moveBackState, moves []groupMove, own map[int]bool, everyMs, nowMs int64) moveBackState {
	for _, m := range moves {
		if m.atMs <= st.seenUntil {
			continue
		}
		st.seenUntil = m.atMs
		if m.from == nil || m.to == nil {
			continue
		}
		fromOwn, toOwn := own[*m.from], own[*m.to]
		switch {
		case !fromOwn && toOwn:
			st.moveBacks++
		case fromOwn && !toOwn && m.reason != "faster" && everyMs > 0:
			hold := everyMs
			if st.holdMs != 0 {
				hold = min(st.holdMs*2, moveBackMaxHold.Milliseconds())
			}
			st.holdMs, st.holdUntil = hold, nowMs+hold
		}
	}
	return st
}

// decideCheck reports whether to ask the group to measure its doors again
// now: the door in use is not one of ours, the group carries traffic (an
// idle group is left alone, so a PC nobody uses wakes nothing), no hold is
// in force, and the last check was long enough ago that the group could
// have gone idle since. Without that last rule each check would keep the
// group busy for the next one, and an unused PC would check every door all
// night.
func decideCheck(st moveBackState, selected *int, groupState string, own map[int]bool, nowMs int64) bool {
	if len(own) == 0 {
		return false
	}
	if selected != nil && own[*selected] {
		return false
	}
	if groupState == "idle" {
		return false
	}
	if st.lastCheckAt > 0 && nowMs-st.lastCheckAt < (groupIdleAfter+groupIdleMargin).Milliseconds() {
		return false
	}
	return nowMs >= st.holdUntil
}

// movesOf lists g's moves by door position, oldest first.
func movesOf(g autoselect.GroupStatus) []groupMove {
	out := make([]groupMove, 0, len(g.Events))
	for _, ev := range g.Events {
		out = append(out, groupMove{from: position(ev.From), to: position(ev.To), reason: ev.Reason, atMs: ev.AtMs})
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].atMs < out[j].atMs })
	return out
}

// proxyGroup is the status of the tunnel's door group, if it runs.
func proxyGroup() (autoselect.GroupStatus, bool) {
	for _, g := range autoselect.Statuses() {
		if g.Tag == config.ProxyTag {
			return g, true
		}
	}
	return autoselect.GroupStatus{}, false
}

// moveBack runs for one tunnel whose group holds our doors. Its methods are
// safe on a nil *moveBack, which is a tunnel without one.
type moveBack struct {
	own     map[int]bool
	everyMs int64
	logs    *LogSink
	// kick asks the group to measure its doors again: autoselect.KickAll.
	kick func()
	// now is the time in Unix milliseconds.
	now func() int64

	mu    sync.Mutex
	state moveBackState

	stop chan struct{}
	done chan struct{}
}

// startMoveBack starts the move back the plan describes, or returns nil
// without one. With an interval it checks on a timer; otherwise it only
// counts the moves back it sees in the door reports.
func startMoveBack(plan *config.MoveBack, logs *LogSink) *moveBack {
	if plan == nil || len(plan.Own) == 0 {
		return nil
	}
	m := &moveBack{
		own:     map[int]bool{},
		everyMs: int64(plan.EveryS) * 1000,
		logs:    logs,
		kick:    autoselect.KickAll,
		now:     func() int64 { return time.Now().UnixMilli() },
	}
	for _, i := range plan.Own {
		m.own[i] = true
	}
	if m.everyMs > 0 {
		m.stop, m.done = make(chan struct{}), make(chan struct{})
		go m.run(time.Duration(m.everyMs) * time.Millisecond)
	}
	return m
}

func (m *moveBack) run(every time.Duration) {
	defer close(m.done)
	ticker := time.NewTicker(every)
	defer ticker.Stop()
	for {
		select {
		case <-m.stop:
			return
		case <-ticker.C:
			if g, ok := proxyGroup(); ok {
				m.tick(g)
			}
		}
	}
}

// tick notes the group's moves and asks it to check its doors when due.
func (m *moveBack) tick(g autoselect.GroupStatus) {
	m.mu.Lock()
	now := m.now()
	m.state = observeMoves(m.state, movesOf(g), m.own, m.everyMs, now)
	due := decideCheck(m.state, position(g.Selected), g.State, m.own, now)
	if due {
		m.state.lastCheckAt = now
	}
	m.mu.Unlock()
	if due {
		m.logs.Printf("[move-back] asking the door group to check our doors again")
		m.kick()
	}
}

// observe notes the moves of g, from a status read made elsewhere.
func (m *moveBack) observe(g autoselect.GroupStatus) {
	if m == nil {
		return
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.state = observeMoves(m.state, movesOf(g), m.own, m.everyMs, m.now())
}

// moveBacks is how many times the group moved back to one of our doors
// since the tunnel started.
func (m *moveBack) moveBacks() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.state.moveBacks
}

// close stops the timer and waits for a check under way.
func (m *moveBack) close() {
	if m == nil || m.stop == nil {
		return
	}
	close(m.stop)
	<-m.done
}
