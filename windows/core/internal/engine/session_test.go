package engine

import (
	"encoding/json"
	"reflect"
	"slices"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The session readings (backend #365), the same cases as Android's
// SessionMeterTest: what a heartbeat learns about how good the session was,
// not only that it was up.

type meterRig struct {
	clock int64
	m     *sessionMeter
}

func newMeterRig(t *testing.T, sampleMs, stallMs, busyBytes int64) *meterRig {
	t.Helper()
	s := sessionSettingsOf(config.Request{SessionSampleMs: sampleMs, SessionStallMs: stallMs, SessionBusyBytes: busyBytes})
	if s == nil {
		t.Fatal("readings off")
	}
	r := &meterRig{}
	r.m = newSessionMeter(*s, func() int64 { return r.clock })
	return r
}

// step is one reading of the one door, ms after the last.
func (r *meterRig) step(up, down int64, ms ...int64) {
	if len(ms) > 0 {
		r.clock += ms[0]
	} else {
		r.clock += r.m.settings.sampleMs
	}
	r.m.take(map[int]doorBytes{0: {up, down}})
}

func (r *meterRig) beat() map[string]any {
	_, _, block := r.m.report(true)
	return block
}

// num reads a value of a session block as the app gets it, through JSON.
func num(t *testing.T, block map[string]any, key string) any {
	t.Helper()
	raw, err := json.Marshal(block[key])
	if err != nil {
		t.Fatal(err)
	}
	var v any
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatal(err)
	}
	if f, ok := v.(float64); ok {
		return int64(f)
	}
	return v
}

func TestReadingsAreOffWithoutAPeriodOrAStallLength(t *testing.T) {
	for _, c := range [][3]int64{{0, 8000, 0}, {1000, 0, 0}, {-5, 8000, 0}} {
		if s := sessionSettingsOf(config.Request{SessionSampleMs: c[0], SessionStallMs: c[1], SessionBusyBytes: c[2]}); s != nil {
			t.Errorf("%v: readings on: %+v", c, s)
		}
	}
	if s := sessionSettingsOf(config.Request{SessionSampleMs: 1000, SessionStallMs: 8000, SessionBusyBytes: -1}); s.busyBytes != 0 {
		t.Errorf("busy bytes %d, want 0", s.busyBytes)
	}
}

func TestThePeriodIsNeverUnderASecondNorOverAMinute(t *testing.T) {
	for given, want := range map[int64]int64{200: 1000, 500_000: 60_000, 5000: 5000} {
		if s := sessionSettingsOf(config.Request{SessionSampleMs: given, SessionStallMs: 8000}); s.sampleMs != want {
			t.Errorf("period %d became %d, want %d", given, s.sampleMs, want)
		}
	}
}

func TestAReadingIsBusyWhenItBroughtDownTheBusyBytes(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 10_000)
	r.step(10, 20_000)
	r.step(10, 5_000)
	r.step(10, 10_000)
	r.step(0, 0)
	s := r.beat()
	if num(t, s, "samples") != int64(4) || num(t, s, "busy_samples") != int64(2) {
		t.Errorf("samples %v busy %v, want 4 and 2", s["samples"], s["busy_samples"])
	}

	r = newMeterRig(t, 1000, 3000, 0)
	r.step(0, 1)
	r.step(5, 0)
	r.step(0, 0)
	if got := num(t, r.beat(), "busy_samples"); got != int64(1) {
		t.Errorf("with no busy bytes any byte down is busy: %v", got)
	}

	// Half a period with half the busy bytes is as busy as a full one.
	r = newMeterRig(t, 2000, 3000, 10_000)
	r.step(0, 5_000, 1000)
	r.step(0, 4_000, 1000)
	if got := num(t, r.beat(), "busy_samples"); got != int64(1) {
		t.Errorf("a short reading is held to the same rate: %v", got)
	}
}

func TestTheSpeedIsTheMedianAndNinetiethPercentile(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	// 125 bytes in a second is one kilobit per second.
	for _, kbps := range []int64{700, 100, 1000, 300, 200, 900, 500, 400, 800, 600} {
		r.step(10, kbps*125)
	}
	r.step(10, 0)
	s := r.beat()
	if num(t, s, "tput_med_kbps") != int64(500) || num(t, s, "tput_p90_kbps") != int64(900) {
		t.Errorf("median %v p90 %v, want 500 and 900", num(t, s, "tput_med_kbps"), num(t, s, "tput_p90_kbps"))
	}

	r = newMeterRig(t, 1000, 3000, 0)
	r.step(10, 0)
	s = r.beat()
	if num(t, s, "tput_med_kbps") != nil || num(t, s, "tput_p90_kbps") != nil {
		t.Errorf("no busy reading, no speed: %v %v", s["tput_med_kbps"], s["tput_p90_kbps"])
	}
}

func TestALongIntervalKeepsItsSpeedsBoundedFromEndToEnd(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	for kbps := int64(1); kbps <= 1500; kbps++ {
		r.step(0, kbps*125)
	}
	if len(r.m.speeds) >= maxSpeeds {
		t.Errorf("%d speeds kept", len(r.m.speeds))
	}
	s := r.beat()
	med, _ := num(t, s, "tput_med_kbps").(int64)
	p90, _ := num(t, s, "tput_p90_kbps").(int64)
	if num(t, s, "busy_samples") != int64(1500) || med < 740 || med > 760 || p90 < 1340 || p90 > 1360 {
		t.Errorf("busy %v median %d p90 %d", s["busy_samples"], med, p90)
	}
}

func TestStalls(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	for range 5 {
		r.step(100, 0)
	}
	r.step(100, 50)
	// Two seconds: under the stall length.
	r.step(100, 0)
	r.step(100, 0)
	r.step(0, 50)
	for range 3 {
		r.step(100, 0)
	}
	s := r.beat()
	// The whole first run, five seconds, and the second's three.
	if num(t, s, "stalls") != int64(2) || num(t, s, "stall_ms") != int64(8000) {
		t.Errorf("stalls %v for %v ms, want 2 for 8000", s["stalls"], s["stall_ms"])
	}

	r = newMeterRig(t, 1000, 8000, 0)
	for range 5 {
		r.step(100, 0)
	}
	if s := r.beat(); num(t, s, "stalls") != int64(0) || num(t, s, "stall_ms") != int64(0) {
		t.Errorf("under the stall length: %v %v", s["stalls"], s["stall_ms"])
	}

	// A reading that sent nothing ends the run.
	r = newMeterRig(t, 1000, 3000, 0)
	r.step(100, 0)
	r.step(100, 0)
	r.step(0, 0)
	r.step(100, 0)
	r.step(100, 0)
	if got := num(t, r.beat(), "stalls"); got != int64(0) {
		t.Errorf("stalls %v, want 0", got)
	}

	// A stall that goes on past a heartbeat is counted once.
	r = newMeterRig(t, 1000, 3000, 0)
	for range 4 {
		r.step(100, 0)
	}
	first := r.beat()
	r.step(100, 0)
	r.step(100, 0)
	second := r.beat()
	if num(t, first, "stalls") != int64(1) || num(t, first, "stall_ms") != int64(4000) ||
		num(t, second, "stalls") != int64(0) || num(t, second, "stall_ms") != int64(2000) {
		t.Errorf("first %v/%v, second %v/%v", first["stalls"], first["stall_ms"], second["stalls"], second["stall_ms"])
	}
}

func TestTheFirstByteDownIsTimedFromTheStartOnce(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	r.step(100, 0)
	if got := num(t, r.beat(), "first_down_ms"); got != nil {
		t.Errorf("first down %v before any", got)
	}
	r.step(100, 0)
	r.step(100, 10)
	r.step(100, 10)
	if got := num(t, r.beat(), "first_down_ms"); got != int64(3000) {
		t.Errorf("first down %v, want 3000", got)
	}
	r.step(0, 99)
	if got := num(t, r.beat(), "first_down_ms"); got != int64(3000) {
		t.Errorf("first down %v, want 3000 still", got)
	}
}

func TestEachDoorKeepsItsOwnBytesForTheInterval(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	r.clock += 1000
	r.m.take(map[int]doorBytes{0: {10, 100}, 2: {5, 50}, 1: {0, 0}})
	r.clock += 1000
	r.m.take(map[int]doorBytes{2: {1, 1}})
	raw, _ := json.Marshal(r.beat()["doors"])
	if string(raw) != "[[0,10,100],[2,6,51]]" {
		t.Errorf("doors %s", raw)
	}
	raw, _ = json.Marshal(r.beat()["doors"])
	if string(raw) != "[]" {
		t.Errorf("doors after the beat %s", raw)
	}
}

func TestAHeartbeatClosesTheIntervalAndKeepsTheTotals(t *testing.T) {
	r := newMeterRig(t, 1000, 1000, 0)
	r.step(100, 0)
	r.step(200, 1000)
	first := r.beat()
	r.clock += 500
	second := r.beat()
	want := func(s map[string]any, key string, v int64) {
		t.Helper()
		if got := num(t, s, key); got != v {
			t.Errorf("%s %v, want %d", key, got, v)
		}
	}
	want(first, "interval_ms", 2000)
	want(first, "samples", 2)
	want(first, "busy_samples", 1)
	want(first, "stalls", 1)
	want(second, "interval_ms", 500)
	want(second, "samples", 0)
	want(second, "busy_samples", 0)
	want(second, "stalls", 0)
	want(second, "stall_ms", 0)
	want(second, "up_total", 300)
	want(second, "down_total", 1000)
}

func TestEveryReportHandsOverTheBytesButOnlyABeatClosesTheInterval(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	r.step(100, 1000)
	up, down, block := r.m.report(false)
	if up != 100 || down != 1000 || block != nil {
		t.Errorf("read %d %d %v", up, down, block)
	}
	r.step(10, 20)
	up, down, block = r.m.report(true)
	if up != 10 || down != 20 || num(t, block, "samples") != int64(2) || num(t, block, "interval_ms") != int64(2000) {
		t.Errorf("beat %d %d %v", up, down, block)
	}
	if up, _, _ := r.m.report(false); up != 0 {
		t.Errorf("bytes handed over twice: %d", up)
	}
}

func TestAReadingAcrossASleepCountsItsBytesButNotAsAReading(t *testing.T) {
	r := newMeterRig(t, 1000, 2000, 0)
	r.step(100, 0)
	r.step(100, 0, 10_000)
	r.step(100, 0)
	r.step(0, 80_000, 10_000)
	s := r.beat()
	for key, v := range map[string]int64{"samples": 2, "busy_samples": 0, "stalls": 0, "down_total": 80_000, "up_total": 300} {
		if got := num(t, s, key); got != v {
			t.Errorf("%s %v, want %d", key, got, v)
		}
	}
}

func TestAFailedReadingIsSkipped(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	r.clock += 1000
	r.m.take(nil)
	r.step(10, 10)
	// The reading after the failure covers both periods.
	if got := num(t, r.beat(), "samples"); got != int64(1) {
		t.Errorf("samples %v, want 1", got)
	}
}

func TestAReportReadsAgainOnlyASecondAfterTheLastReading(t *testing.T) {
	r := newMeterRig(t, 5000, 3000, 0)
	if r.m.readingDue() {
		t.Error("due at once")
	}
	r.clock += 999
	if r.m.readingDue() {
		t.Error("due after 999 ms")
	}
	r.clock++
	if !r.m.readingDue() {
		t.Error("not due after a second")
	}
	r.step(0, 0, 0)
	if r.m.readingDue() {
		t.Error("due right after a reading")
	}
}

func TestTheSessionBlockHasTheShapeTheAppSends(t *testing.T) {
	r := newMeterRig(t, 1000, 3000, 0)
	r.step(100, 200)
	raw, err := json.Marshal(r.beat())
	if err != nil {
		t.Fatal(err)
	}
	var s map[string]any
	if err := json.Unmarshal(raw, &s); err != nil {
		t.Fatal(err)
	}
	var keys []string
	for k := range s {
		keys = append(keys, k)
	}
	slices.Sort(keys)
	want := []string{"busy_samples", "doors", "down_total", "first_down_ms", "interval_ms", "samples",
		"stall_ms", "stalls", "tput_med_kbps", "tput_p90_kbps", "up_total"}
	if !reflect.DeepEqual(keys, want) {
		t.Errorf("keys %v", keys)
	}
	if s["tput_med_kbps"] != float64(1) || s["first_down_ms"] == nil {
		t.Errorf("block %s", raw)
	}
	// Small: it rides inside a heartbeat's diag, which the backend caps.
	if len(raw) >= 400 {
		t.Errorf("%d bytes", len(raw))
	}
}
