package engine

import (
	"encoding/json"
	"fmt"
	"net/url"
	"reflect"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// doorEntry is the app's entry for a door whose backend outbound dials the
// test door at link, with network as its transport.
func doorEntry(t *testing.T, link, network string) string {
	t.Helper()
	u, err := url.Parse(link)
	if err != nil {
		t.Fatal(err)
	}
	port, _ := strconv.Atoi(u.Port())
	entry := map[string]any{"outbound": map[string]any{
		"tag": "proxy", "protocol": "vless",
		"settings": map[string]any{"vnext": []any{map[string]any{
			"address": u.Hostname(), "port": port,
			"users": []any{map[string]any{"id": testUUID, "encryption": "none", "level": 8}},
		}}},
		"streamSettings": map[string]any{"network": network, "security": "none"},
	}}
	raw, err := json.Marshal(entry)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// A door with the backend's outbound is dialled with it: here the link
// points where nothing listens, and only the outbound reaches the door.
func TestABackendOutboundCarriesTheTunnel(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	dead := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#dead", testUUID, freePort(t))
	e := testEngine(url)

	st, err := e.Connect(config.Request{Link: dead, DoorOutbounds: []string{doorEntry(t, link, "tcp")}})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()
	if hits.Load() == 0 {
		t.Error("the probe never reached the web server through the backend's outbound")
	}
}

// When the core will not start the backend's outbound, the doors are built
// again from their links, as Android does (CoreStart).
func TestABackendOutboundTheCoreRefusesFallsBackToTheLink(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	// The pinned core removed the h2 transport and refuses a config with it.
	st, err := e.Connect(config.Request{Link: link, DoorOutbounds: []string{doorEntry(t, link, "h2")}})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected through the link", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()
	if log := strings.Join(e.opts.Logs.Tail(0), "\n"); !strings.Contains(log, "the backend's door outbounds did not start") {
		t.Errorf("the fall back is not in the log:\n%s", log)
	}
}

// With the backend's session readings on, the heartbeat's stats read
// carries the session block, and any other read does not.
func TestTheSessionBlockRidesTheHeartbeat(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	st, err := e.Connect(config.Request{Link: link, SessionSampleMs: 1000, SessionStallMs: 3000})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()

	// A read takes a fresh reading only a second after the last one, which
	// was the core's start.
	time.Sleep(1100 * time.Millisecond)
	first := e.Stats(false)
	if first["session"] != nil {
		t.Errorf("a read that is not a beat carries the session: %v", first)
	}
	stats := e.Stats(true)
	block, _ := stats["session"].(map[string]any)
	if block == nil {
		t.Fatalf("no session block: %v", stats)
	}
	raw, _ := json.Marshal(block)
	var s struct {
		DownTotal int64     `json:"down_total"`
		Doors     [][]int64 `json:"doors"`
	}
	if err := json.Unmarshal(raw, &s); err != nil {
		t.Fatal(err)
	}
	// The verification's bytes, read when the beat asked, on door 0.
	if s.DownTotal <= 0 || len(s.Doors) != 1 || s.Doors[0][0] != 0 {
		t.Errorf("session %s", raw)
	}
	firstDown, _ := first["bytes_down"].(int64)
	beatDown, _ := stats["bytes_down"].(int64)
	if firstDown <= 0 || firstDown+beatDown != s.DownTotal {
		t.Errorf("bytes down %d then %d, session down %d: every byte is handed over once", firstDown, beatDown, s.DownTotal)
	}
}

// Behind a community link the running group ranks every door that is not
// ours last, and its report counts the moves back.
func TestOwnDoorsRankFirstInTheRunningGroup(t *testing.T) {
	url, addr, _ := web(t)
	shared, closeShared := door(t, addr)
	defer closeShared()
	ours, closeOurs := door(t, addr)
	defer closeOurs()
	e := testEngine(url)

	st, err := e.Connect(config.Request{Link: shared, Alternates: []string{ours}, OwnDoors: []int{1}, MoveBackEverySec: 60})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	if e.running().moveBack == nil {
		t.Error("no move back for a group that holds our door")
	}
	defer e.Disconnect()

	raw, _ := e.TunnelStats()["door_status"].(string)
	var report struct {
		MoveBacks *int `json:"move_backs"`
		Doors     []struct {
			Index     int   `json:"index"`
			PenaltyMs int64 `json:"penalty_ms"`
		} `json:"doors"`
	}
	if err := json.Unmarshal([]byte(raw), &report); err != nil {
		t.Fatalf("door_status %q: %v", raw, err)
	}
	got := map[int]int64{}
	for _, d := range report.Doors {
		got[d.Index] = d.PenaltyMs
	}
	if want := map[int]int64{0: config.OwnFirstPenalty, 1: 0}; !reflect.DeepEqual(got, want) {
		t.Errorf("penalties by door %v, want %v", got, want)
	}
	if report.MoveBacks == nil {
		t.Errorf("no move_backs in %s", raw)
	}

	e.Disconnect()
	if e.running().moveBack != nil {
		t.Error("the move back outlived the tunnel")
	}
}

// The door in use is readable at any time, without taking the bytes the next
// heartbeat reports.
func TestDoorIndexIsTheDoorNewConnectionsGoThrough(t *testing.T) {
	url, addr, _ := web(t)
	first, closeFirst := door(t, addr)
	defer closeFirst()
	second, closeSecond := door(t, addr)
	defer closeSecond()
	e := testEngine(url)
	if i, ok := e.DoorIndex(); ok {
		t.Fatalf("door %d with no tunnel up", i)
	}

	connect := func(req config.Request) {
		t.Helper()
		st, err := e.Connect(req)
		if err != nil {
			t.Fatal(err)
		}
		if st = settle(t, e, st.Seq); st.State != Connected {
			t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
		}
	}
	connect(config.Request{Link: first, Alternates: []string{second}})
	defer e.Disconnect()
	for want := range 2 {
		if !autoselect.PinMember(config.ProxyTag, config.MemberTag(want)) {
			t.Fatalf("the group holds no door %d", want)
		}
		if i, ok := e.DoorIndex(); !ok || i != want {
			t.Errorf("door %d (%v), want %d", i, ok, want)
		}
	}
	if down, _ := e.TunnelStats()["bytes_down"].(int64); down == 0 {
		t.Error("reading the door took the bytes of the next report")
	}

	// A tunnel with one door has no group to ask.
	connect(config.Request{Link: first})
	if i, ok := e.DoorIndex(); ok {
		t.Errorf("door %d for a tunnel that holds one", i)
	}
	e.Disconnect()
	if i, ok := e.DoorIndex(); ok {
		t.Errorf("door %d after the tunnel closed", i)
	}
}
