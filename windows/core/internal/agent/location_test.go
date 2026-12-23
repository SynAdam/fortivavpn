package agent

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

func uris(paths []Path) string {
	var b strings.Builder
	for _, p := range paths {
		b.WriteString(p.URI)
	}
	return b.String()
}

func TestThePickedServerGoesFirstUntilAConnectHadToGoElsewhere(t *testing.T) {
	now := time.Now()
	paths := []Path{path(1, 1, "a"), path(2, 1, "b"), path(2, 2, "c"), path(3, 1, "d")}
	last := func(server, inbound int) *DoorKey { return &DoorKey{ServerID: server, InboundID: inbound} }
	for name, c := range map[string]struct {
		m      Memory
		failed map[DoorKey]time.Time
		want   string
	}{
		"nothing known":              {Memory{}, nil, "abcd"},
		"no pick":                    {Memory{LastDoor: last(3, 1)}, nil, "dabc"},
		"a pick":                     {Memory{Picked: 2, LastDoor: last(3, 1)}, nil, "bcda"},
		"the pick's own last door":   {Memory{Picked: 2, LastDoor: last(2, 2)}, nil, "cbad"},
		"a pick that did not work":   {Memory{Picked: 2, PickMissed: true, LastDoor: last(3, 1)}, nil, "dbca"},
		"a pick that is not here":    {Memory{Picked: 9, LastDoor: last(3, 1)}, nil, "dabc"},
		"a picked door that failed":  {Memory{Picked: 2}, map[DoorKey]time.Time{{2, 1}: now.Add(-time.Minute)}, "cadb"},
		"every picked door closed":   {Memory{Picked: 2}, map[DoorKey]time.Time{{2, 1}: now.Add(-2 * time.Minute), {2, 2}: now.Add(-time.Minute)}, "adbc"},
		"a failure that is long ago": {Memory{Picked: 2}, map[DoorKey]time.Time{{2, 1}: now.Add(-time.Hour)}, "bcad"},
	} {
		if got := uris(Order(paths, c.m, c.failed, now, 10*time.Minute)); got != c.want {
			t.Errorf("%s: order %s, want %s", name, got, c.want)
		}
	}
}

func TestSpareDoorsAreDialledInTheBackendsOrder(t *testing.T) {
	// The backend puts an open door of a spare server before a door nobody
	// has measured, so the mark moves nothing.
	paths := []Path{path(1, 1, "a"), path(2, 1, "b"), path(1, 2, "c"), path(3, 1, "d")}
	paths[1].Spare, paths[3].Spare = true, true
	if got := uris(Order(paths, Memory{}, nil, time.Now(), time.Minute)); got != "abcd" {
		t.Fatalf("order %s, want the backend's", got)
	}
}

func link(host, place string) string {
	return "vless://" + testUUID + "@" + host + ":443?type=tcp&security=none#" + strings.ReplaceAll(place, " ", "%20")
}

func labels(list []Location) string {
	var out []string
	for _, l := range list {
		out = append(out, fmt.Sprintf("%d %s", l.ServerID, l.Label))
	}
	return strings.Join(out, ", ")
}

func TestTheLocationsLeaveOutSparesButThePickedOneAndTheOneInUse(t *testing.T) {
	c := &Configs{
		Paths: []Path{
			{ServerID: 1, InboundID: 1, Door: "x", URI: link("192.0.2.1", "Fortiva DE Nuremberg")},
			{ServerID: 1, InboundID: 2, Door: "y", URI: link("192.0.2.1", "Fortiva DE Nuremberg")},
			{ServerID: 2, InboundID: 1, Door: "x", URI: link("192.0.2.2", "Fortiva FI Helsinki"), Spare: true},
			{ServerID: 3, InboundID: 1, Door: "x", URI: link("192.0.2.3", "Fortiva FR Paris"), Spare: true},
			// A second server in a city that is listed already.
			{ServerID: 4, InboundID: 1, Door: "x", URI: link("192.0.2.4", "Fortiva DE Nuremberg")},
		},
		Locations: locations{{ServerID: 9, Label: "Fortiva NL Amsterdam"}, {ServerID: 8, Label: "Fortiva FI Helsinki"}},
	}
	at := func(server int, label string) Location { return Location{ServerID: server, Label: label} }
	none := Location{}
	const others = ", 9 Fortiva NL Amsterdam, 8 Fortiva FI Helsinki"
	for name, w := range map[string]struct {
		picked, inUse Location
		want          string
	}{
		"nothing chosen":          {none, none, "1 Fortiva DE Nuremberg" + others},
		"one picked":              {at(2, "Fortiva FI Helsinki"), none, "1 Fortiva DE Nuremberg, 2 Fortiva FI Helsinki, 9 Fortiva NL Amsterdam"},
		"one in use":              {none, at(3, "Fortiva FR Paris"), "1 Fortiva DE Nuremberg, 3 Fortiva FR Paris" + others},
		"two in the same city":    {at(1, "Fortiva DE Nuremberg"), at(4, "Fortiva DE Nuremberg"), "1 Fortiva DE Nuremberg" + others},
		"the city's second":       {none, at(4, "Fortiva DE Nuremberg"), "4 Fortiva DE Nuremberg" + others},
		"picked, not on the list": {at(7, "Fortiva SE Stockholm"), none, "1 Fortiva DE Nuremberg" + others + ", 7 Fortiva SE Stockholm"},
		"its city with another server": {at(6, "Fortiva NL Amsterdam"), none,
			"1 Fortiva DE Nuremberg, 6 Fortiva NL Amsterdam, 8 Fortiva FI Helsinki"},
		"in use, not on the list": {none, at(7, "Fortiva SE Stockholm"), "1 Fortiva DE Nuremberg" + others + ", 7 Fortiva SE Stockholm"},
		"picked, with no name":    {at(7, ""), none, "1 Fortiva DE Nuremberg" + others},
		// Its own doors are not here, and those of another server there are.
		"picked, gone from its city": {at(7, "Fortiva DE Nuremberg"), none, "1 Fortiva DE Nuremberg" + others},
		"in use, gone from its city": {none, at(7, "Fortiva DE Nuremberg"), "1 Fortiva DE Nuremberg" + others},
	} {
		if got := labels(c.Places(w.picked, w.inUse)); got != w.want {
			t.Errorf("%s: %s, want %s", name, got, w.want)
		}
	}

	// With nothing left to show, every server is shown.
	all := &Configs{Paths: []Path{c.Paths[2], c.Paths[3]}}
	if got := labels(all.Places(none, none)); got != "2 Fortiva FI Helsinki, 3 Fortiva FR Paris" {
		t.Errorf("every server spare: %s", got)
	}
	// Links without a server's id cannot be chosen, and before the first
	// answer there is nothing to choose.
	old := &Configs{Configs: []string{link("192.0.2.1", "Fortiva DE Nuremberg")}}
	var before *Configs
	if a, b := old.Places(none, none), before.Places(none, none); len(a)+len(b) != 0 {
		t.Errorf("links without an id: %v, no answer: %v", a, b)
	}
}

func TestABadNewKeyNeverCostsTheRouterItsDoors(t *testing.T) {
	for name, c := range map[string]struct {
		extra, spare string
		places       string
		marked       bool
	}{
		"as documented":    {`"locations":[{"server_id":9,"country_code":"NL","city":"Amsterdam","label":"Fortiva NL Amsterdam"}],"pick":"later"`, `true`, "9 Fortiva NL Amsterdam", true},
		"wrong types":      {`"locations":{"server_id":9},"pick":7`, `"true"`, "", false},
		"null":             {`"locations":null,"pick":null`, `null`, "", false},
		"some bad entries": {`"locations":[3,{"server_id":"9","label":"a"},{"server_id":0,"label":"b"},{"server_id":8},{"server_id":7,"label":"Fortiva FI Helsinki"}]`, `1`, "7 Fortiva FI Helsinki", false},
	} {
		var got Configs
		raw := `{"paths":[{"server_id":1,"inbound_id":1,"door":"x","uri":"vless://x","spare":` + c.spare + `}],"quota":{"unlimited":true},` + c.extra + `}`
		if err := json.Unmarshal([]byte(raw), &got); err != nil {
			t.Errorf("%s: the whole answer was refused: %v", name, err)
			continue
		}
		if len(got.Usable()) != 1 || bool(got.Paths[0].Spare) != c.marked || labels(got.Locations) != c.places || !got.Quota.Unlimited {
			t.Errorf("%s: read as %+v", name, got)
		}
	}
}

func TestAnAnswerWithoutTheNewKeysIsSavedAsBefore(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewStore(dir)
	var c Configs
	if err := json.Unmarshal([]byte(`{"configs":["a"],"paths":[{"server_id":1,"inbound_id":1,"door":"x","label":"l","uri":"u"}],"quota":{"unlimited":true}}`), &c); err != nil {
		t.Fatal(err)
	}
	_ = s.SaveConfigs(&c)
	_ = s.SaveMemory(Memory{LastDoor: &DoorKey{ServerID: 1, InboundID: 1}})
	for _, name := range []string{configsFile, memoryFile} {
		data, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			t.Fatal(err)
		}
		for _, key := range []string{"spare", "locations", "pick"} {
			if strings.Contains(string(data), key) {
				t.Errorf("%s holds %q: %s", name, key, data)
			}
		}
	}
}

// places is a backend that sends one open door for each server of ids.
func places(t *testing.T, target string, ids ...int) *backend {
	t.Helper()
	b := &backend{quota: Quota{Unlimited: true}}
	for _, id := range ids {
		b.paths = append(b.paths, placed(t, target, id))
	}
	return b
}

func placed(t *testing.T, target string, id int) Path {
	t.Helper()
	uri, _, _ := strings.Cut(door(t, target), "#")
	return Path{ServerID: id, InboundID: 1, Door: "tcp-reality", URI: fmt.Sprintf("%s#Fortiva%%20Place%%20%d", uri, id)}
}

func choose(t *testing.T, ag *Agent, server int) bool {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	return ag.SetLocation(ctx, server)
}

func through(ag *Agent, server int) func() bool {
	return func() bool {
		st := ag.Status()
		return st.State == StateConnected && st.Door != nil && st.Door.ServerID == server
	}
}

// quiet keeps the timers of the agent out of a test, so a call or a
// connect only comes from what the test does.
func quiet(o *Options) { o.HeartbeatEach, o.RefreshEvery = time.Hour, time.Hour }

func TestChoosingALocationMovesTheTunnelAndSurvivesARestart(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2)
	dir := t.TempDir()
	ag, _ := testAgent(t, b, probeURL, dir, quiet)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = ag.Run(ctx); close(done) }()
	waitFor(t, "the router is connected", through(ag, 1))

	first := b.lastAsked()
	if first["offers"] != true {
		t.Fatalf("the call for the doors said %v", first)
	}
	if _, ok := first["picked_server_id"]; ok {
		t.Fatalf("a pick was sent before there was one: %v", first)
	}
	st := ag.Status()
	if st.Picked != 0 || st.PickWaits || st.Location != "Fortiva Place 1" || labels(st.Locations) != "1 Fortiva Place 1, 2 Fortiva Place 2" {
		t.Fatalf("status %+v", st)
	}

	if !choose(t, ag, 2) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))
	// The doors were here, so the backend hears of it once the tunnel is up.
	waitFor(t, "the backend is told of the choice", func() bool { return b.lastAsked()["picked_server_id"] == float64(2) })
	// Both sessions reach the backend, the first one's end too.
	waitFor(t, "the first session's end is reported", func() bool { return contains(b.eventTypes(), "disconnected") })
	cancel()
	<-done

	// The choice is kept by the next start.
	again, _ := testAgent(t, b, probeURL, dir, quiet)
	start(t, again)
	waitFor(t, "a restarted router goes through the chosen location", through(again, 2))
	if st := again.Status(); st.Picked != 2 || st.PickWaits {
		t.Fatalf("status after a restart %+v", st)
	}

	// Back to automatic: the backend's order again, without the pick.
	if !choose(t, again, 0) {
		t.Fatal("automatic was refused")
	}
	waitFor(t, "the tunnel is back on the backend's first door", through(again, 1))
	waitFor(t, "the backend hears there is no pick", func() bool {
		_, ok := b.lastAsked()["picked_server_id"]
		return !ok
	})
	if m := again.o.Store.LoadMemory(); m.Picked != 0 || m.PickedPlace != "" || m.LastDoor == nil || m.LastDoor.ServerID != 1 {
		t.Fatalf("memory %+v", m)
	}
}

func TestALocationKnownOnlyByNameIsFetchedWhileTheTunnelStaysUp(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	far := placed(t, probeAddr, 9)
	arrive := false
	b.more = func(body map[string]any) map[string]any {
		if body["picked_server_id"] == float64(9) {
			if arrive {
				return map[string]any{"paths": append(append([]Path(nil), b.paths...), far)}
			}
			return map[string]any{"pick": "later", "locations": []any{}}
		}
		return map[string]any{"locations": []Location{{ServerID: 9, Label: "Fortiva NL Amsterdam"}}}
	}
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	if got := labels(ag.Status().Locations); got != "1 Fortiva Place 1, 9 Fortiva NL Amsterdam" {
		t.Fatalf("locations %s", got)
	}

	// Not now: the tunnel stays, the choice is kept and still has its name.
	seq := eng.Status().Seq
	if choose(t, ag, 9) {
		t.Fatal("a location without doors was said to be here")
	}
	time.Sleep(300 * time.Millisecond)
	st := ag.Status()
	if !through(ag, 1)() || eng.Status().Seq != seq {
		t.Fatalf("the tunnel was touched before the doors were here: %+v", st)
	}
	if st.Picked != 9 || !st.PickWaits || labels(st.Locations) != "1 Fortiva Place 1, 9 Fortiva NL Amsterdam" {
		t.Fatalf("status while the choice waits %+v", st)
	}

	// Asked again, the backend has the doors.
	b.mu.Lock()
	arrive = true
	b.mu.Unlock()
	if !choose(t, ag, 9) {
		t.Fatal("the doors came and were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
	if st := ag.Status(); st.PickWaits || st.Location != "Fortiva Place 9" {
		t.Fatalf("status %+v", st)
	}
}

func TestALaterAnswerBringsTheChosenLocation(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	far := placed(t, probeAddr, 9)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		o.HeartbeatEach, o.RefreshEvery = time.Hour, 500*time.Millisecond
	})
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	// No "pick" in the answer, as from a backend that does not know of it:
	// the same as "later".
	if choose(t, ag, 9) {
		t.Fatal("a location without doors was said to be here")
	}
	if st := ag.Status(); st.Picked != 9 || !st.PickWaits {
		t.Fatalf("the choice was not kept: %+v", st)
	}
	b.mu.Lock()
	b.paths = append(b.paths, far)
	b.mu.Unlock()
	waitFor(t, "the tunnel moves once the doors come", through(ag, 9))
}

func TestARefusedLocationIsForgotten(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	b.more = func(body map[string]any) map[string]any {
		if body["picked_server_id"] != nil {
			return map[string]any{"pick": "no"}
		}
		return nil
	}
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	if choose(t, ag, 9) {
		t.Fatal("a refused location was said to be here")
	}
	if st := ag.Status(); st.Picked != 0 || st.PickWaits || !through(ag, 1)() {
		t.Fatalf("status after a refusal %+v", st)
	}
	if m := ag.o.Store.LoadMemory(); m.Picked != 0 {
		t.Fatalf("the refused location is still saved: %+v", m)
	}
	if c, err := ag.o.Store.LoadConfigs(); err != nil || c.Pick != "" {
		t.Fatalf("the refusal was saved with the doors: %+v %v", c, err)
	}
}

func TestTheBackendOutOfReachKeepsTheTunnelAndTheChoice(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	b.down.Store(true)
	if choose(t, ag, 9) {
		t.Fatal("a location without doors was said to be here")
	}
	if st := ag.Status(); st.Picked != 9 || !st.PickWaits || !through(ag, 1)() {
		t.Fatalf("status %+v", st)
	}
	// The doors of a server on the list are here without the backend.
	if !choose(t, ag, 2) {
		t.Fatal("a listed location was not found while the backend was out of reach")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))
}

func TestAChosenLocationThatIsDownDoesNotSlowTheConnectsAfterIt(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	closed := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#Fortiva%%20Place%%202", testUUID, deadPort(t))
	open := placed(t, probeAddr, 2)
	b.paths = append(b.paths, Path{ServerID: 2, InboundID: 5, Door: "tcp-reality", URI: closed})
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	before := eng.Status().Seq
	if !choose(t, ag, 2) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the router tried it and came back", func() bool {
		return ag.o.Store.LoadMemory().PickMissed && through(ag, 1)() && eng.Status().Seq != before
	})
	m := ag.o.Store.LoadMemory()
	if m.Picked != 2 {
		t.Fatalf("the choice was dropped: %+v", m)
	}
	// Its failure is long past, and the door that worked still goes first.
	got := Order(ag.currentConfigs().Usable(), m, nil, time.Now(), time.Minute)
	if got[0].ServerID != 1 || got[1].ServerID != 2 {
		t.Fatalf("order %+v", got)
	}
	// It is not moved on its own again, also when an answer is fresh.
	ag.Refresh()
	time.Sleep(500 * time.Millisecond)
	if !through(ag, 1)() {
		t.Fatalf("the tunnel moved by itself: %+v", ag.Status())
	}

	// The person chooses it again once it works.
	b.mu.Lock()
	b.paths[1].URI = open.URI
	b.mu.Unlock()
	if !choose(t, ag, 2) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))
	if m := ag.o.Store.LoadMemory(); m.PickMissed {
		t.Fatalf("memory %+v", m)
	}
}

func TestAConnectThatHadToGoPastTheLocationIsRemembered(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	// A router that starts again with a choice made before. Nothing is asked
	// of it meanwhile, so only the connect can notice.
	saved := &Configs{Paths: []Path{b.paths[0], shut(t, 2)}, Quota: b.quota, FetchedAt: time.Now()}
	if err := ag.o.Store.SaveConfigs(saved); err != nil {
		t.Fatal(err)
	}
	if err := ag.o.Store.SaveMemory(Memory{Picked: 2, PickedPlace: "Fortiva Place 2"}); err != nil {
		t.Fatal(err)
	}
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	if m := ag.o.Store.LoadMemory(); m.Picked != 2 || !m.PickMissed {
		t.Fatalf("memory %+v", m)
	}
}

func TestTryAgainAsksTheBackendWhenTheKeptDoorsDoNotOpen(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	b.paths = append(b.paths, shut(t, 9))
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	if !choose(t, ag, 9) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the router tried it and came back", func() bool {
		return ag.o.Store.LoadMemory().PickMissed && through(ag, 1)()
	})
	waitFor(t, "the backend is told of the choice", func() bool { return b.lastAsked()["picked_server_id"] == float64(9) })
	b.answers("later", b.paths[0])
	refreshed(t, ag)
	if st := ag.Status(); st.Picked != 9 || !st.PickWaits {
		t.Fatalf("status with doors that do not open %+v", st)
	}

	seq, calls := eng.Status().Seq, len(b.fetchTimes())
	if choose(t, ag, 9) {
		t.Fatal("doors that do not open were said to be here")
	}
	if len(b.fetchTimes()) == calls {
		t.Fatal("the backend was not asked again")
	}
	waitFor(t, "the kept doors were tried again", func() bool { return ag.o.Store.LoadMemory().PickMissed })
	if !through(ag, 1)() || eng.Status().Seq != seq {
		t.Fatalf("the tunnel was touched: %+v", ag.Status())
	}
}

func TestALocationChosenWhileTurnedOffWaitsForTheNextConnect(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2)
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	ag.SetPaused(true)
	waitFor(t, "the router is paused", func() bool { return ag.Status().State == StatePaused })
	if !choose(t, ag, 2) {
		t.Fatal("the doors of a listed location were not found")
	}
	time.Sleep(200 * time.Millisecond)
	if eng.Status().State == engine.Connected || ag.Status().State != StatePaused {
		t.Fatal("choosing a location turned the router on")
	}
	ag.SetPaused(false)
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))
}

func TestTheListOfLocationsHoldsNoLink(t *testing.T) {
	b := places(t, "127.0.0.1:1", 1, 2)
	ag, _ := testAgent(t, b, "http://127.0.0.1:1/", t.TempDir())
	ag.configs = &Configs{Paths: b.paths}
	out, err := json.Marshal(ag.Status())
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(out), "Fortiva Place 2") || strings.Contains(string(out), testUUID) || strings.Contains(string(out), "vless") {
		t.Fatalf("status %s", out)
	}
}

// refreshed asks for the doors again and waits until the answer is in use.
func refreshed(t *testing.T, ag *Agent) {
	t.Helper()
	before := ag.currentConfigs()
	ag.Refresh()
	waitFor(t, "a new answer is in use", func() bool { return ag.currentConfigs() != before })
}

// answers makes the backend send these doors from now on, and the word when
// a choice was sent.
func (b *backend) answers(word string, paths ...Path) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.paths = paths
	b.more = func(body map[string]any) map[string]any {
		if word == "" || body["picked_server_id"] == nil {
			return nil
		}
		return map[string]any{"pick": word}
	}
}

func shut(t *testing.T, id int) Path {
	t.Helper()
	p := placed(t, "127.0.0.1:1", id)
	p.URI = fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#Fortiva%%20Place%%20%d", testUUID, deadPort(t), id)
	return p
}

func TestAnAnswerWithoutTheChosenLocationKeepsItsDoors(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 9, 3)
	dir := t.TempDir()
	ag, eng := testAgent(t, b, probeURL, dir, quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	if !choose(t, ag, 9) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
	waitFor(t, "the backend is told of the choice", func() bool { return !ag.backendUntold() })

	// Its panel is slow, so the answer lacks it, and no other server works.
	b.answers("later", shut(t, 1), shut(t, 3))
	seq := eng.Status().Seq
	refreshed(t, ag)
	if st := ag.Status(); !through(ag, 9)() || eng.Status().Seq != seq || st.PickWaits || st.Picked != 9 {
		t.Fatalf("status after an answer without the location in use %+v", st)
	}
	// In its old place, and on the flash too.
	saved, err := ag.o.Store.LoadConfigs()
	if err != nil {
		t.Fatal(err)
	}
	if got := labels(saved.Places(Location{}, Location{})); got != "1 Fortiva Place 1, 9 Fortiva Place 9, 3 Fortiva Place 3" {
		t.Fatalf("saved locations %s", got)
	}
	// The tunnel drops once. Only the location chosen before works.
	eng.Disconnect()
	waitFor(t, "the tunnel is back on the chosen location", func() bool { return eng.Status().Seq > seq+1 && through(ag, 9)() })

	// The person chooses another one: the next answer is all there is.
	b.answers("later", placed(t, probeAddr, 1), shut(t, 3))
	refreshed(t, ag)
	if !choose(t, ag, 1) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the other location", through(ag, 1))
	waitFor(t, "the doors of the location left are gone", func() bool { return !ag.currentConfigs().Has(9) })
}

func TestARefusalDropsTheDoorsKeptForALocation(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 9)
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	choose(t, ag, 9)
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
	first := b.paths[0]
	b.answers("later", first)
	refreshed(t, ag)
	if !ag.currentConfigs().Has(9) {
		t.Fatal("the doors were dropped on later")
	}
	b.answers("no", first)
	seq := eng.Status().Seq
	refreshed(t, ag)
	if st := ag.Status(); ag.currentConfigs().Has(9) || st.Picked != 0 || eng.Status().Seq != seq {
		t.Fatalf("status after a refusal %+v", st)
	}
	// The place in use is on the list as long as it is in use.
	if got := labels(ag.Status().Locations); got != "1 Fortiva Place 1, 9 Fortiva Place 9" {
		t.Fatalf("locations %s", got)
	}
}

// A backend that knows none of the new keys can send fewer servers to a call
// around the tunnel than to one through it.
func TestARestartGoesStraightToALocationThatOnlySomeAnswersHold(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 9)
	near := b.paths[:1]
	b.more = func(body map[string]any) map[string]any {
		if body["via_tunnel"] == true {
			return nil
		}
		return map[string]any{"paths": near}
	}
	dir := t.TempDir()
	ag, _ := testAgent(t, b, probeURL, dir, quiet)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = ag.Run(ctx); close(done) }()
	waitFor(t, "the router is connected", through(ag, 1))
	refreshed(t, ag)
	if !choose(t, ag, 9) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
	cancel()
	<-done

	again, eng := testAgent(t, b, probeURL, dir, quiet)
	start(t, again)
	waitFor(t, "the router is connected again", func() bool { return again.Status().State == StateConnected })
	if st := again.Status(); !through(again, 9)() || st.PickWaits {
		t.Fatalf("status after a restart %+v", st)
	}
	seq := eng.Status().Seq
	refreshed(t, again)
	if eng.Status().Seq != seq {
		t.Fatal("a refresh interrupted the tunnel")
	}
}

func TestTheDoorsOfTheChosenLocationOutliveAUsedUpAllowance(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2, 3)
	b.paths[2].Spare = true
	dir := t.TempDir()
	ag, _ := testAgent(t, b, probeURL, dir, quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	choose(t, ag, 2)
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))

	first := b.paths[0]
	spent := Quota{LimitBytes: 100, UsedBytes: 100, Blocked: true}
	b.answers("")
	b.mu.Lock()
	b.quota = spent
	b.mu.Unlock()
	ag.Refresh()
	waitFor(t, "the router says its data is used up", func() bool { return ag.Status().State == StateNoData })
	const listed = "1 Fortiva Place 1, 2 Fortiva Place 2"
	st := ag.Status()
	if st.PickWaits || st.Picked != 2 || labels(st.Locations) != listed {
		t.Fatalf("status without data %+v", st)
	}
	// Choosing one now is no failure: it comes with the doors.
	if !choose(t, ag, 1) || !choose(t, ag, 2) {
		t.Fatal("a choice made without data was reported as a failure")
	}
	if st := ag.Status(); st.PickWaits || st.Picked != 2 || labels(st.Locations) != listed {
		t.Fatalf("status after a choice without data %+v", st)
	}
	// A restart keeps the list too, and no link is in it.
	saved, err := ag.o.Store.LoadConfigs()
	if err != nil || labels(saved.Locations) != listed || len(saved.Paths) != 0 {
		t.Fatalf("saved %+v %v", saved, err)
	}

	// The data is back, and the chosen location's panel is slow.
	b.answers("later", first)
	b.mu.Lock()
	b.quota = Quota{Unlimited: true}
	b.mu.Unlock()
	ag.Refresh()
	waitFor(t, "the router goes to the chosen location", through(ag, 2))
}

func TestALocationWhoseDoorsAreHereWaitsForNoCall(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2, 3)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))

	// The tunnel stalled: no call is answered, and one is under way.
	release := make(chan struct{})
	b.mu.Lock()
	b.hold = func(map[string]any) <-chan struct{} { return release }
	b.mu.Unlock()
	t.Cleanup(sync.OnceFunc(func() { close(release) }))
	asked := len(b.fetchTimes())
	ag.Refresh()
	waitFor(t, "a refresh is under way", func() bool { return len(b.fetchTimes()) > asked })
	for _, server := range []int{2, 3} {
		// The list is old too, and the next connect does not wait for a new
		// one.
		ag.markStale()
		began := time.Now()
		if !choose(t, ag, server) {
			t.Fatalf("the doors of location %d were not found", server)
		}
		if took := time.Since(began); took > 3*time.Second {
			t.Fatalf("the choice of location %d waited %v", server, took)
		}
		waitFor(t, "the tunnel goes through the chosen location", through(ag, server))
		if took := time.Since(began); took > 8*time.Second {
			t.Fatalf("the tunnel to location %d waited %v for a call", server, took)
		}
		waitFor(t, "the backend is asked after it", func() bool { return b.lastAsked()["picked_server_id"] == float64(server) })
	}
	if !choose(t, ag, 0) {
		t.Fatal("automatic was refused")
	}
	waitFor(t, "the tunnel is back on the backend's first door", through(ag, 1))
}

func TestACheckOfTheTunnelDoesNotHoldUpAChoice(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2)
	checking := make(chan struct{}, 1)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet, func(o *Options) {
		o.LivenessEvery = 100 * time.Millisecond
		o.Liveness = func(ctx context.Context) error {
			select {
			case checking <- struct{}{}:
			default:
			}
			<-ctx.Done()
			return ctx.Err()
		}
	})
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	<-checking
	began := time.Now()
	choose(t, ag, 2)
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))
	if took := time.Since(began); took > 10*time.Second {
		t.Fatalf("the move waited %v for the check", took)
	}
}

func TestTheCoreStaysOnTheChosenLocationWhileItWorks(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2, 3)
	for i := range b.paths {
		b.paths[i].PenaltyMs = int64(i+1) * 1000
	}
	// A second server in the city of the one that gets chosen.
	link, _, _ := strings.Cut(b.paths[2].URI, "#")
	b.paths[2].URI = link + "#Fortiva%20Place%202"
	rec := &recorder{}
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet, func(o *Options) { rec.Tunnel, o.Tunnel = o.Tunnel, rec })
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	choose(t, ag, 2)
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 2))
	choose(t, ag, 0)
	waitFor(t, "the tunnel is back on the backend's first door", through(ag, 1))
	rec.mu.Lock()
	defer rec.mu.Unlock()
	var got [][]int64
	for _, req := range rec.reqs {
		got = append(got, req.Penalties)
	}
	want := [][]int64{{1000, 2000, 3000}, {2000, 1000 + config.OwnFirstPenalty, 3000}, {1000, 2000, 3000}}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("penalties %v, want %v", got, want)
	}
}

// moved makes the core's group go to its door at i, as it does by itself when
// the one in use fails or another one is much faster.
func moved(t *testing.T, i int) {
	t.Helper()
	if !autoselect.PinMember(config.ProxyTag, config.MemberTag(i)) {
		t.Fatalf("the tunnel holds no door %d", i)
	}
}

func TestTheLocationIsTheOneTheCoreMovedTo(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2)
	b.paths[1].Spare = true
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	choose(t, ag, 1)
	waitFor(t, "the backend is told of the choice", func() bool { return !ag.backendUntold() })
	if got := labels(ag.Status().Locations); got != "1 Fortiva Place 1" {
		t.Fatalf("locations %s", got)
	}

	seq := eng.Status().Seq
	moved(t, 1)
	st := ag.Status()
	if st.Location != "Fortiva Place 2" || st.Door.ServerID != 2 || labels(st.Locations) != "1 Fortiva Place 1, 2 Fortiva Place 2" {
		t.Fatalf("status after the core moved %+v", st)
	}
	// The router leaves that alone until the person asks for it.
	refreshed(t, ag)
	time.Sleep(300 * time.Millisecond)
	if eng.Status().Seq != seq {
		t.Fatal("a refresh interrupted the tunnel")
	}
	if !choose(t, ag, 1) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel is back on the chosen location", func() bool { return eng.Status().Seq > seq && through(ag, 1)() })
}

func TestAChoiceMovesToTheOtherServerOfItsPlace(t *testing.T) {
	for _, word := range []string{"", "no"} {
		t.Run("pick "+word, func(t *testing.T) {
			probeURL, probeAddr := probe(t)
			helsinki := func(id int) Path {
				p := placed(t, probeAddr, id)
				link, _, _ := strings.Cut(p.URI, "#")
				p.URI = link + "#Fortiva%20FI%20Helsinki"
				return p
			}
			first, four, five := placed(t, probeAddr, 1), helsinki(4), helsinki(5)
			b := places(t, probeAddr)
			b.answers(word, first, four)
			dir := t.TempDir()
			ag, eng := testAgent(t, b, probeURL, dir, quiet)
			ctx, cancel := context.WithCancel(context.Background())
			done := make(chan struct{})
			go func() { _ = ag.Run(ctx); close(done) }()
			waitFor(t, "the router is connected", through(ag, 1))
			choose(t, ag, 4)
			waitFor(t, "the tunnel goes through the chosen location", through(ag, 4))
			waitFor(t, "the backend is told of the choice", func() bool { return !ag.backendUntold() })

			// The chosen server is gone, and its city has another one. The
			// tunnel is in that city, so it stays up.
			b.answers(word, first, five)
			seq := eng.Status().Seq
			refreshed(t, ag)
			time.Sleep(300 * time.Millisecond)
			st := ag.Status()
			if eng.Status().Seq != seq || st.Picked != 5 || st.PickWaits || labels(st.Locations) != "1 Fortiva Place 1, 5 Fortiva FI Helsinki" {
				t.Fatalf("status after the server went %+v", st)
			}
			refreshed(t, ag)
			if got := b.lastAsked()["picked_server_id"]; got != float64(5) {
				t.Fatalf("the backend was told of pick %v", got)
			}
			cancel()
			<-done

			// The same after a restart, from a choice of the server that is
			// gone, and the place can be chosen.
			s, _ := NewStore(dir)
			_ = s.SaveMemory(Memory{Picked: 4, PickedPlace: "Fortiva FI Helsinki"})
			_ = s.SaveConfigs(&Configs{Paths: []Path{first}, Quota: Quota{Unlimited: true}})
			again, _ := testAgent(t, b, probeURL, dir, quiet)
			start(t, again)
			waitFor(t, "a restarted router goes to the same place", through(again, 5))
			if !choose(t, again, 5) {
				t.Fatal("the place could not be chosen")
			}
		})
	}
}

// filtered is a door that takes the connection and never answers.
func filtered(t *testing.T, id int) Path {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			t.Cleanup(func() { c.Close() })
		}
	}()
	p := shut(t, id)
	p.URI = fmt.Sprintf("vless://%s@%s?type=tcp&security=none#Fortiva%%20Place%%20%d", testUUID, l.Addr(), id)
	return p
}

func TestAWaitingLocationWhoseDoorsDoNotOpenLeavesTheTunnelUp(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), quiet, func(o *Options) { o.PingTimeout = 700 * time.Millisecond })
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	if choose(t, ag, 9) {
		t.Fatal("a location without doors was said to be here")
	}
	seq := eng.Status().Seq
	b.answers("", b.paths[0], filtered(t, 9))
	ag.Refresh()
	waitFor(t, "the doors were tried", func() bool { return ag.o.Store.LoadMemory().PickMissed })
	if st := ag.Status(); !through(ag, 1)() || eng.Status().Seq != seq || st.Picked != 9 {
		t.Fatalf("the tunnel was touched for doors that do not open: %+v", st)
	}

	// One that opens is worth a short interruption, and the person asks.
	b.answers("", b.paths[0], placed(t, probeAddr, 9))
	refreshed(t, ag)
	if !choose(t, ag, 9) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
}

// gate holds the connects of an agent until release is closed.
type gate struct {
	Tunnel
	entered, release chan struct{}
}

func (g *gate) Connect(req config.Request) (engine.Status, error) {
	select {
	case g.entered <- struct{}{}:
	default:
	}
	<-g.release
	return g.Tunnel.Connect(req)
}

func TestAChoiceMadeWhileConnectingTakesEffect(t *testing.T) {
	for _, c := range []struct{ was, chosen, want int }{{2, 0, 1}, {0, 2, 2}, {2, 3, 3}} {
		t.Run(fmt.Sprintf("from %d to %d", c.was, c.chosen), func(t *testing.T) {
			probeURL, probeAddr := probe(t)
			b := places(t, probeAddr, 1, 2, 3)
			dir := t.TempDir()
			s, _ := NewStore(dir)
			_ = s.SaveMemory(Memory{Picked: c.was})
			g := &gate{entered: make(chan struct{}, 1), release: make(chan struct{})}
			ag, _ := testAgent(t, b, probeURL, dir, quiet, func(o *Options) { g.Tunnel, o.Tunnel = o.Tunnel, g })
			start(t, ag)
			<-g.entered
			if !choose(t, ag, c.chosen) {
				t.Fatal("the choice was refused")
			}
			close(g.release)
			waitFor(t, "the tunnel follows the choice", through(ag, c.want))
			waitFor(t, "the next connects start there", func() bool {
				m := ag.o.Store.LoadMemory()
				return m.Picked == c.chosen && m.LastDoor != nil && m.LastDoor.ServerID == c.want
			})
		})
	}
}

func TestTheStatusTellsACallUnderWayFromOneThatFailed(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	release := make(chan struct{})
	b.mu.Lock()
	b.hold = func(body map[string]any) <-chan struct{} { return release }
	b.mu.Unlock()
	asked := len(b.fetchTimes())
	done := make(chan bool, 1)
	go func() { done <- ag.SetLocation(context.Background(), 9) }()
	waitFor(t, "the choice is asked for", func() bool { return len(b.fetchTimes()) > asked })
	if st := ag.Status(); st.Picked != 9 || !st.PickAsking || st.PickWaits {
		t.Fatalf("status during the call %+v", st)
	}
	close(release)
	if <-done {
		t.Fatal("a location without doors was said to be here")
	}
	if st := ag.Status(); st.Picked != 9 || st.PickAsking || !st.PickWaits {
		t.Fatalf("status after the call %+v", st)
	}
}

func TestARefreshAskedForBeforeAChoiceDoesNotReplaceItsAnswer(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	far, slow := placed(t, probeAddr, 9), make(chan struct{})
	b.mu.Lock()
	b.more = func(body map[string]any) map[string]any {
		if body["picked_server_id"] == float64(9) {
			return map[string]any{"paths": append(append([]Path(nil), b.paths...), far)}
		}
		return nil
	}
	b.hold = func(body map[string]any) <-chan struct{} {
		if body["picked_server_id"] == nil {
			return slow
		}
		return nil
	}
	b.mu.Unlock()
	asked := len(b.fetchTimes())
	refresh, choice := make(chan error, 1), make(chan bool, 1)
	go func() { refresh <- ag.fetch(context.Background(), false) }()
	waitFor(t, "the refresh is under way", func() bool { return len(b.fetchTimes()) > asked })
	go func() { choice <- ag.SetLocation(context.Background(), 9) }()
	waitFor(t, "the choice is made", func() bool { return ag.Status().Picked == 9 })
	if n := len(b.fetchTimes()); n != asked+1 {
		t.Fatalf("%d calls at once", n-asked)
	}
	// A choice does not wait for another call longer than its own time.
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	if err := ag.fetch(ctx, false); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("a call behind another one ended with %v", err)
	}
	close(slow)
	if err := <-refresh; err != nil {
		t.Fatal(err)
	}
	if !<-choice {
		t.Fatal("the doors of the choice were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
}

func TestARefusalOfAnEarlierChoiceLeavesTheNewOne(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1, 2)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	// The status says connected a moment before stay begins. A choice made
	// in that moment is untold when stay begins, and stay then asks for the
	// doors too. If its call goes first, it carries the first choice and is
	// held. The second choice cuts it short, and SetLocation's own call
	// then carries the second choice, which this backend refuses. A refresh
	// is served only by stay, so after it the only call for the first
	// choice is SetLocation's.
	refreshed(t, ag)
	slow := make(chan struct{})
	b.answers("no", b.paths[0])
	b.mu.Lock()
	b.hold = func(body map[string]any) <-chan struct{} {
		if body["picked_server_id"] == float64(9) {
			return slow
		}
		return nil
	}
	b.mu.Unlock()
	asked := len(b.fetchTimes())
	first := make(chan bool, 1)
	go func() { first <- ag.SetLocation(context.Background(), 9) }()
	waitFor(t, "the first choice is asked for", func() bool { return len(b.fetchTimes()) > asked })
	if !choose(t, ag, 2) {
		t.Fatal("the doors of a listed location were not found")
	}
	waitFor(t, "the tunnel goes through the second choice", through(ag, 2))
	// The answer to the first choice lacks the second one too.
	b.mu.Lock()
	b.more = nil
	b.mu.Unlock()
	close(slow)
	if <-first {
		t.Fatal("a refused location was said to be here")
	}
	if st := ag.Status(); st.Picked != 2 || !ag.currentConfigs().Has(2) {
		t.Fatalf("the second choice was dropped: %+v", st)
	}
}

func TestARefusalNextToTheDoorsIsNone(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := places(t, probeAddr, 1)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	b.answers("no", b.paths[0], placed(t, probeAddr, 9))
	if !choose(t, ag, 9) {
		t.Fatal("the doors came and were not found")
	}
	waitFor(t, "the tunnel goes through the chosen location", through(ag, 9))
	if st := ag.Status(); st.Picked != 9 {
		t.Fatalf("status %+v", st)
	}
}

func TestTheNewestMemoryIsTheOneSaved(t *testing.T) {
	old := syncFile
	t.Cleanup(func() { syncFile = old })
	writing, release := make(chan struct{}), make(chan struct{})
	var first sync.Once
	syncFile = func(*os.File) error {
		first.Do(func() { close(writing); <-release })
		return nil
	}
	ag, _ := testAgent(t, places(t, "127.0.0.1:1", 1), "http://127.0.0.1:1/", t.TempDir())
	var both sync.WaitGroup
	both.Go(func() { ag.SetPaused(true) })
	<-writing
	// A second write waits for the first. What changes meanwhile is in it.
	both.Go(func() { ag.SetPaused(false) })
	waitFor(t, "the second change is made", func() bool { return !ag.paused() })
	time.Sleep(200 * time.Millisecond)
	ag.mu.Lock()
	ag.memory.Picked = 7
	ag.mu.Unlock()
	close(release)
	both.Wait()
	if m := ag.o.Store.LoadMemory(); m.Paused || m.Picked != 7 {
		t.Fatalf("an older memory was saved last: %+v", m)
	}
}
