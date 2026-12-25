package agent

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

// marked is p with the backend's marks on it.
func marked(p Path, busy, drain bool) Path {
	p.Busy, p.Drain = flag(busy), flag(drain)
	return p
}

func TestTheDoorThatLastWorkedIsLeftAsideForABusyServerAsTheAppLeavesIt(t *testing.T) {
	now := time.Now()
	a := path(1, 1, "a")
	busy := []Path{a, marked(path(2, 1, "b"), true, false), marked(path(2, 2, "c"), true, false), path(3, 1, "d")}
	drain := []Path{a, marked(path(2, 1, "b"), true, true), marked(path(2, 2, "c"), true, true), path(3, 1, "d")}
	// The backend sends drain alone too: it is busy all the same.
	drainOnly := []Path{a, marked(path(2, 1, "b"), false, true), path(3, 1, "d")}
	onItsOwn := []Path{busy[2], busy[1], a, busy[3]}
	onAnotherBusy := []Path{marked(path(4, 1, "e"), true, false), busy[1], a}
	// A mark is on every door of a server. One door without it still
	// starts the order on the same server.
	onItsOwnUnmarked := []Path{path(2, 2, "c"), busy[1], a}
	last := func(server, inbound int) *DoorKey { return &DoorKey{ServerID: server, InboundID: inbound} }
	for name, c := range map[string]struct {
		paths  []Path
		m      Memory
		failed map[DoorKey]time.Time
		leaves bool
		want   string
	}{
		"busy, never left":                        {busy, Memory{LastDoor: last(2, 1)}, nil, true, "abcd"},
		"left an hour ago":                        {busy, Memory{LastDoor: last(2, 1), BusyLeft: now.Add(-time.Hour)}, nil, false, "bacd"},
		"left a day ago":                          {busy, Memory{LastDoor: last(2, 1), BusyLeft: now.Add(-25 * time.Hour)}, nil, true, "abcd"},
		"left at a time to come":                  {busy, Memory{LastDoor: last(2, 1), BusyLeft: now.Add(time.Hour)}, nil, true, "abcd"},
		"to be emptied, left an hour":             {drain, Memory{LastDoor: last(2, 1), BusyLeft: now.Add(-time.Hour)}, nil, true, "abcd"},
		"to be emptied, only drain":               {drainOnly, Memory{LastDoor: last(2, 1), BusyLeft: now.Add(-time.Hour)}, nil, true, "abd"},
		"its server picked":                       {drain, Memory{LastDoor: last(2, 1), Picked: 2}, nil, false, "bcad"},
		"another server picked":                   {drain, Memory{LastDoor: last(2, 1), Picked: 3, PickMissed: true}, nil, false, "bdac"},
		"not busy":                                {busy, Memory{LastDoor: last(3, 1)}, nil, false, "dabc"},
		"the order starts on its own":             {onItsOwn, Memory{LastDoor: last(2, 1)}, nil, false, "bcad"},
		"the order starts on another busy server": {onAnotherBusy, Memory{LastDoor: last(2, 1)}, nil, false, "bea"},
		"the order starts on its own, unmarked":   {onItsOwnUnmarked, Memory{LastDoor: last(2, 1)}, nil, false, "bca"},
		"not in the answer":                       {busy, Memory{LastDoor: last(5, 1)}, nil, false, "abcd"},
		"failed lately":                           {drain, Memory{LastDoor: last(2, 1)}, map[DoorKey]time.Time{{2, 1}: now.Add(-time.Minute)}, false, "acdb"},
		"no door worked yet":                      {drain, Memory{}, nil, false, "abcd"},
	} {
		leaves := leavesBusy(c.paths, c.m, c.failed, now, 10*time.Minute)
		order := c.m
		if leaves {
			order.LastDoor = nil
		}
		got := uris(Order(c.paths, order, c.failed, now, 10*time.Minute))
		if leaves != c.leaves || got != c.want {
			t.Errorf("%s: leaves %v with order %s, want %v with %s", name, leaves, got, c.leaves, c.want)
		}
	}
}

func TestOnlyAPlainTrueMarksADoor(t *testing.T) {
	for marks, want := range map[string][2]bool{
		``:                               {false, false},
		`,"busy":true`:                   {true, false},
		`,"busy":true,"drain":true`:      {true, true},
		`,"drain":true`:                  {true, true},
		`,"busy":"true","drain":1`:       {false, false},
		`,"busy":null,"drain":"yes"`:     {false, false},
		`,"busy":false,"drain":false`:    {false, false},
		`,"busy":[true],"drain":{"a":1}`: {false, false},
	} {
		var c Configs
		raw := `{"paths":[{"server_id":1,"inbound_id":1,"door":"x","uri":"vless://x"` + marks + `}],"quota":{"unlimited":true}}`
		if err := json.Unmarshal([]byte(raw), &c); err != nil {
			t.Errorf("%s: the whole answer was refused: %v", marks, err)
			continue
		}
		p := c.Usable()[0]
		if p.busy() != want[0] || bool(p.Drain) != want[1] {
			t.Errorf("%s: busy %v drain %v, want %v", marks, p.busy(), bool(p.Drain), want)
		}
	}
}

func TestTheMarksAreNeverSavedNorKept(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewStore(dir)
	c := &Configs{
		Paths: []Path{marked(path(1, 1, "a"), true, false), marked(path(2, 1, "b"), true, true)},
		Quota: Quota{Unlimited: true},
	}
	if err := s.SaveConfigs(c); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(filepath.Join(dir, configsFile))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(data), "busy") || strings.Contains(string(data), "drain") {
		t.Fatalf("the saved answer holds a mark: %s", data)
	}
	if !c.Paths[0].busy() || !bool(c.Paths[1].Drain) {
		t.Fatalf("saving took the marks off the answer in use: %+v", c.Paths)
	}
	saved, err := s.LoadConfigs()
	if err != nil || len(saved.Paths) != 2 || saved.Paths[0].busy() || saved.Paths[1].busy() {
		t.Fatalf("read back %+v %v", saved, err)
	}

	// A change of the marks alone writes nothing.
	syncs := 0
	was := syncFile
	syncFile = func(f *os.File) error { syncs++; return was(f) }
	t.Cleanup(func() { syncFile = was })
	c.Paths[0].Busy = false
	if err := s.SaveConfigs(c); err != nil || syncs != 0 {
		t.Fatalf("a change of a mark wrote the file (%d syncs, %v)", syncs, err)
	}

	// The doors of a chosen server kept from an earlier answer say nothing
	// of which server is busy now.
	now := &Configs{Paths: []Path{path(1, 1, "a")}}
	if !now.keep(c, 2) || now.doorsOf(2)[0].busy() || !bool(c.Paths[1].Drain) {
		t.Fatalf("kept %+v from %+v", now.Paths, c.Paths)
	}
}

// unmarked copies the fields of the file one by one, so a field added to
// Configs with a json name must be added there too.
func TestTheSavedAnswerKeepsEveryFieldTheFileHolds(t *testing.T) {
	at := time.Date(2026, 12, 24, 0, 0, 0, 0, time.UTC)
	c := &Configs{
		Configs:   []string{"a"},
		Paths:     []Path{path(1, 1, "a")},
		Quota:     Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 20, ResetsAt: &at},
		Locations: locations{{ServerID: 2, Label: "Fortiva Place 2"}},
		Pick:      pickLater,
		Gift:      &GiftEvent{ID: 1, Picture: "gift", EndsAt: at, BytesPerDay: 1 << 30},
		held:      true,
		FetchedAt: at,
	}
	v := reflect.ValueOf(*c)
	for i := range v.NumField() {
		f := v.Type().Field(i)
		if f.IsExported() && f.Tag.Get("json") != "-" && v.Field(i).IsZero() {
			t.Fatalf("give %s a value here", f.Name)
		}
	}
	want, _ := json.Marshal(c)
	got, _ := json.Marshal(c.unmarked())
	if string(got) != string(want) {
		t.Fatalf("saved %s, want %s", got, want)
	}
}

func TestTheDayOfTheLastLeaveIsSavedOnlyOnceThereIsOne(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewStore(dir)
	if err := s.SaveMemory(Memory{LastDoor: &DoorKey{ServerID: 1, InboundID: 1}}); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(filepath.Join(dir, memoryFile))
	if strings.Contains(string(data), "busy") {
		t.Fatalf("memory without a leave: %s", data)
	}
	at := time.Date(2026, 12, 23, 18, 0, 0, 0, time.UTC)
	if err := s.SaveMemory(Memory{BusyLeft: at}); err != nil {
		t.Fatal(err)
	}
	if m := s.LoadMemory(); !m.BusyLeft.Equal(at) {
		t.Fatalf("read back %+v", m)
	}
}

// busyBackend sends a closed door of one server first, then an open door of
// another one with the marks, to a router whose door that last worked is
// the marked one.
func busyBackend(t *testing.T, probeAddr, dir string, drain bool) (*backend, Path) {
	t.Helper()
	b := &backend{quota: Quota{Unlimited: true}}
	two := marked(placed(t, probeAddr, 2), true, drain)
	b.paths = []Path{shut(t, 1), two}
	s, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.SaveMemory(Memory{LastDoor: &DoorKey{ServerID: 2, InboundID: 1}}); err != nil {
		t.Fatal(err)
	}
	return b, two
}

// run starts ag and returns what stops it.
func run(ag *Agent) func() {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = ag.Run(ctx); close(done) }()
	return func() { cancel(); <-done }
}

func TestABusyServerIsLeftOnceADayAndUsedWhenNothingElseWorks(t *testing.T) {
	probeURL, probeAddr := probe(t)
	dir := t.TempDir()
	b, two := busyBackend(t, probeAddr, dir, false)
	ag, _ := testAgent(t, b, probeURL, dir, quiet)
	stop := run(ag)
	// Left aside, and still the one door that opens.
	waitFor(t, "the router is connected through the busy server", through(ag, 2))
	stop()
	m := ag.o.Store.LoadMemory()
	if m.BusyLeft.IsZero() || m.LastDoor == nil || m.LastDoor.ServerID != 2 {
		t.Fatalf("memory after the leave %+v", m)
	}

	// The first server opens. The day's leave is used, so the door that
	// last worked goes first again, after a restart too.
	b.answers("", placed(t, probeAddr, 1), two)
	again, _ := testAgent(t, b, probeURL, dir, quiet)
	start(t, again)
	waitFor(t, "the router is connected", func() bool { return again.Status().State == StateConnected })
	if !through(again, 2)() {
		t.Fatalf("the busy server's door was left twice in a day: %+v", again.Status())
	}
}

func TestAServerToBeEmptiedIsLeftOnEveryConnect(t *testing.T) {
	probeURL, probeAddr := probe(t)
	dir := t.TempDir()
	b, two := busyBackend(t, probeAddr, dir, true)
	ag, _ := testAgent(t, b, probeURL, dir, quiet)
	stop := run(ag)
	waitFor(t, "the router is connected through the server to be emptied", through(ag, 2))
	stop()
	if m := ag.o.Store.LoadMemory(); m.BusyLeft.IsZero() {
		t.Fatalf("memory after the leave %+v", m)
	}

	b.answers("", placed(t, probeAddr, 1), two)
	again, _ := testAgent(t, b, probeURL, dir, quiet)
	start(t, again)
	waitFor(t, "the router is connected through the backend's first server", through(again, 1))
	if m := again.o.Store.LoadMemory(); m.LastDoor == nil || m.LastDoor.ServerID != 1 {
		t.Fatalf("memory after the second leave %+v", m)
	}
}

// A Refresh, from a Premium code or the control socket, can come while a
// fetch saves the answer it has just put in use. The save must read only
// what it writes, because Refresh changes FetchedAt of the answer in use.
// go test -race reports it when the save reads more.
func TestARefreshWhileTheDoorsAreSavedTouchesNothingTheSaveReads(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := &backend{quota: Quota{Unlimited: true}, paths: []Path{placed(t, probeAddr, 1)}}
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), quiet)
	start(t, ag)
	waitFor(t, "the router is connected", through(ag, 1))
	before := len(b.fetchTimes())
	for end := time.Now().Add(2 * time.Second); time.Now().Before(end); {
		ag.Refresh()
		time.Sleep(time.Millisecond)
	}
	if n := len(b.fetchTimes()) - before; n < 50 {
		t.Fatalf("only %d fetches while refreshing", n)
	}
}
