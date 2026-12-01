package engine

import (
	"testing"

	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The move back to our doors from a community link, the same cases as
// Android's MoveBackTest: which moves it counts, when it holds off, and when
// it asks the group to check again. Door 0 is the community link, doors 2
// and 3 are ours.

var (
	ownDoors = map[int]bool{2: true, 3: true}
	everyMs  = int64(60_000)
)

func at(i int) *int { return &i }

func move(from *int, to int, reason string, atMs int64) groupMove {
	return groupMove{from: from, to: at(to), reason: reason, atMs: atMs}
}

func TestAMoveFromTheLinkToOneOfOursCountsOnce(t *testing.T) {
	moves := []groupMove{move(nil, 0, "startup", 1), move(at(0), 2, "faster", 5)}
	once := observeMoves(moveBackState{}, moves, ownDoors, everyMs, 10)
	if once.moveBacks != 1 || once.seenUntil != 5 {
		t.Errorf("after one read %+v", once)
	}
	// The group lists the same moves again on the next read.
	if again := observeMoves(once, moves, ownDoors, everyMs, 20); again.moveBacks != 1 {
		t.Errorf("counted again: %+v", again)
	}
}

func TestTheStartAndMovesAmongOursAreNotMovesBack(t *testing.T) {
	moves := []groupMove{move(nil, 2, "startup", 1), move(at(2), 3, "failover", 2), move(at(0), 1, "failover", 3)}
	if st := observeMoves(moveBackState{}, moves, ownDoors, everyMs, 10); st.moveBacks != 0 {
		t.Errorf("%+v", st)
	}
}

func TestAFailoverFromOursHoldsOffAndTheHoldDoubles(t *testing.T) {
	first := observeMoves(moveBackState{}, []groupMove{move(at(2), 0, "failover", 1)}, ownDoors, everyMs, 1_000)
	if first.holdMs != everyMs || first.holdUntil != 1_000+everyMs {
		t.Errorf("first hold %+v", first)
	}
	second := observeMoves(first, []groupMove{move(at(2), 0, "failover", 2)}, ownDoors, everyMs, 2_000)
	if second.holdMs != 2*everyMs {
		t.Errorf("second hold %+v", second)
	}
	st := second
	for i := int64(3); i <= 12; i++ {
		st = observeMoves(st, []groupMove{move(at(3), 0, "failover", i)}, ownDoors, everyMs, 3_000)
	}
	if st.holdMs != moveBackMaxHold.Milliseconds() {
		t.Errorf("hold %d, want the longest", st.holdMs)
	}
	// With no interval there is no hold.
	if st := observeMoves(moveBackState{}, []groupMove{move(at(2), 0, "failover", 1)}, ownDoors, 0, 1_000); st.holdUntil != 0 {
		t.Errorf("held without an interval: %+v", st)
	}
}

func TestMovesAcrossTheGroupsListOfSixteenAreCountedByTime(t *testing.T) {
	var first []groupMove
	for i := 1; i <= 16; i++ {
		if i%2 == 0 {
			first = append(first, move(at(0), 2, "faster", int64(i)))
		} else {
			first = append(first, move(at(2), 0, "faster", int64(i)))
		}
	}
	st := observeMoves(moveBackState{}, first, ownDoors, 0, 100)
	if st.moveBacks != 8 {
		t.Errorf("move backs %d, want 8", st.moveBacks)
	}
	// The list dropped its oldest moves and gained two new ones.
	later := append(first[2:], move(at(1), 3, "faster", 17), move(at(0), 2, "faster", 18))
	if st := observeMoves(st, later, ownDoors, 0, 200); st.moveBacks != 10 {
		t.Errorf("move backs %d, want 10", st.moveBacks)
	}
}

func TestItAsksForACheckOnlyOffOurDoorsWhileBusyAndNotHeld(t *testing.T) {
	free := moveBackState{}
	cases := []struct {
		st       moveBackState
		selected *int
		state    string
		own      map[int]bool
		now      int64
		want     bool
	}{
		{free, at(0), "ok", ownDoors, 10, true},
		{free, at(1), "degraded", ownDoors, 10, true},
		{free, at(2), "ok", ownDoors, 10, false},
		{free, at(0), "idle", ownDoors, 10, false},
		{free, at(0), "ok", nil, 10, false},
		{moveBackState{holdUntil: 100, holdMs: 60}, at(0), "ok", ownDoors, 99, false},
		{moveBackState{holdUntil: 100, holdMs: 60}, at(0), "ok", ownDoors, 100, true},
	}
	for i, c := range cases {
		if got := decideCheck(c.st, c.selected, c.state, c.own, c.now); got != c.want {
			t.Errorf("case %d: %v, want %v", i, got, c.want)
		}
	}
}

func TestAfterACheckItWaitsUntilTheGroupCouldHaveGoneIdle(t *testing.T) {
	checked := moveBackState{lastCheckAt: 1_000}
	wait := (groupIdleAfter + groupIdleMargin).Milliseconds()
	if decideCheck(checked, at(0), "ok", ownDoors, 1_000+60_000) || decideCheck(checked, at(0), "ok", ownDoors, 1_000+wait-1) {
		t.Error("checked again too soon")
	}
	if !decideCheck(checked, at(0), "ok", ownDoors, 1_000+wait) {
		t.Error("not checked again once the group could have gone idle")
	}
}

// simulate ticks every everyMs for forMs, with new connections at traffic,
// against a group that is idle once it has gone groupIdleAfter with no new
// connection and counts a check as one, and returns the times of the checks.
func simulate(every, forMs int64, traffic []int64) []int64 {
	var st moveBackState
	var lastTraffic int64
	var checks []int64
	for now := int64(0); now < forMs; {
		now += every
		for _, ts := range traffic {
			if ts > now-every && ts <= now {
				lastTraffic = max(lastTraffic, ts)
			}
		}
		state := "ok"
		if now-lastTraffic >= groupIdleAfter.Milliseconds() {
			state = "idle"
		}
		if decideCheck(st, at(0), state, ownDoors, now) {
			st.lastCheckAt = now
			lastTraffic = now
			checks = append(checks, now)
		}
	}
	return checks
}

func TestAPCNobodyUsesStopsCheckingSoonAfterItsLastConnection(t *testing.T) {
	hour := int64(60 * 60 * 1000)
	if got := simulate(everyMs, hour, []int64{30_000}); len(got) != 1 || got[0] != 60_000 {
		t.Errorf("checks %v, want [60000]", got)
	}
	if got := simulate(30_000, hour, []int64{30_000}); len(got) != 1 || got[0] != 30_000 {
		t.Errorf("checks %v, want [30000]", got)
	}
}

func TestAPCInUseIsStillChecked(t *testing.T) {
	hour := int64(60 * 60 * 1000)
	var busy []int64
	for i := int64(1); i <= 180; i++ {
		busy = append(busy, i*20_000)
	}
	checks := simulate(everyMs, hour, busy)
	if len(checks) < 14 {
		t.Errorf("%d checks", len(checks))
	}
	for i := 1; i < len(checks); i++ {
		if checks[i]-checks[i-1] < groupIdleAfter.Milliseconds() {
			t.Errorf("checks %d ms apart", checks[i]-checks[i-1])
		}
	}
	// Above the group's idle time the backend's interval is kept.
	if slow := simulate(5*60_000, hour, busy); len(slow) != 12 {
		t.Errorf("%d checks at 5 minutes, want 12", len(slow))
	}
}

// A tick reads the group, counts the move back it shows, and asks for a
// check only while the door in use is not ours.
func TestATickCountsAndAsks(t *testing.T) {
	kicks := 0
	m := startMoveBack(&config.MoveBack{Own: []int{2, 3}}, NewLogSink(nil, false))
	m.everyMs = everyMs
	m.kick = func() { kicks++ }
	m.now = func() int64 { return 1_000 }

	g := autoselect.GroupStatus{
		Tag: config.ProxyTag, Selected: "proxy@0", State: "ok",
		Events: []autoselect.SwitchEvent{{From: "", To: "proxy@0", Reason: "startup", AtMs: 1}},
	}
	m.tick(g)
	if kicks != 1 || m.moveBacks() != 0 {
		t.Errorf("on the link: %d kicks, %d move backs", kicks, m.moveBacks())
	}
	g.Selected = "proxy@2"
	g.Events = append(g.Events, autoselect.SwitchEvent{From: "proxy@0", To: "proxy@2", Reason: "faster", AtMs: 2})
	m.now = func() int64 { return 1_000_000 }
	m.tick(g)
	if kicks != 1 || m.moveBacks() != 1 {
		t.Errorf("on our door: %d kicks, %d move backs", kicks, m.moveBacks())
	}
	m.close()
	if startMoveBack(nil, nil) != nil || startMoveBack(&config.MoveBack{}, nil) != nil {
		t.Error("a move back without our doors")
	}
}

// The longest interval the config passes on starts a timer and stops it.
// A longer one overflowed the timer's length and panicked the service.
func TestTheLongestIntervalStartsAndStops(t *testing.T) {
	m := startMoveBack(&config.MoveBack{Own: []int{1}, EveryS: config.MaxMoveBackEvery}, NewLogSink(nil, false))
	m.close()
}
