package engine

import (
	"math"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/stats"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The session readings the backend asks the tunnel for (backend issue
// #365): how good the tunnel's session is, read off the core's byte
// counters at a set period while the tunnel runs. Android's tunnel process
// takes the same readings (service/SessionMeter.kt), and the app sends them
// to the backend with its heartbeat.

const (
	// minSampleMs: never faster than once a second. The door group reads
	// the same counters every 500 ms to see which door still brings bytes
	// back, and every reading here resets them. A burst that lands just
	// before a reset is gone before the group sees it, about one burst in
	// four at one reading a second and one in twenty at five.
	minSampleMs = 1000
	maxSampleMs = 60_000
	// maxSpeeds is the most busy-reading speeds one interval keeps.
	maxSpeeds = 600
	// gapPeriods: a reading more than this many periods after the last
	// spans a time the PC slept.
	gapPeriods = 3
)

// sessionSettings are the backend's settings for the readings.
type sessionSettings struct {
	sampleMs, stallMs, busyBytes int64
}

// sessionSettingsOf returns the settings of req, or nil when the readings
// are off: no period or no stall length. A period outside minSampleMs and
// maxSampleMs is brought inside them.
func sessionSettingsOf(req config.Request) *sessionSettings {
	if req.SessionSampleMs <= 0 || req.SessionStallMs <= 0 {
		return nil
	}
	return &sessionSettings{
		sampleMs:  min(max(req.SessionSampleMs, minSampleMs), maxSampleMs),
		stallMs:   req.SessionStallMs,
		busyBytes: max(req.SessionBusyBytes, 0),
	}
}

// doorBytes is what one door moved, up and down.
type doorBytes struct{ up, down int64 }

// sessionMeter keeps three spans of readings:
//
//   - The session, since the core started: bytes each way, and how long the
//     first byte down took to arrive.
//   - Since the last report of any kind: bytes each way. That is what the
//     app has always been handed, so a heartbeat's bytes mean what they did.
//   - Since the last heartbeat's report (the interval): how many readings,
//     how many were busy and how fast those were, the stalls, and the bytes
//     of each door.
//
// Counters and times only: no address, app or destination. Pure logic with
// the clock passed in (now, in milliseconds that never go back), so a test
// can drive it. Not safe for concurrent use: session holds it under a lock.
type sessionMeter struct {
	settings sessionSettings
	now      func() int64

	startedAt     int64
	lastReadingAt int64

	upTotal, downTotal int64
	firstDownMs        *int64

	sinceReportUp, sinceReportDown int64

	intervalStartedAt                     int64
	samples, busySamples, stalls, stalled int64
	doors                                 map[int]*doorBytes

	// speeds are the interval's busy readings in kbps. Bounded: past
	// maxSpeeds it keeps every other value and from then on takes every
	// second busy reading, then every fourth, and so on, so a long interval
	// (the app closed for hours) is still sampled from end to end.
	speeds      []int64
	speedStride int64
	busySeen    int64

	// The run of readings that sent data and got nothing back, so far.
	runMs      int64
	runCounted bool
}

func newSessionMeter(settings sessionSettings, now func() int64) *sessionMeter {
	at := now()
	return &sessionMeter{
		settings: settings, now: now,
		startedAt: at, lastReadingAt: at, intervalStartedAt: at,
		doors: map[int]*doorBytes{}, speedStride: 1,
	}
}

// readingDue reports whether a reading now would come at least
// minSampleMs after the last one. A report takes a fresh reading only then.
func (m *sessionMeter) readingDue() bool {
	return m.now()-m.lastReadingAt >= minSampleMs
}

// take adds one reading of the counters: the bytes each door moved since the
// previous one, by the door's position. A nil reading is one that failed. It
// is skipped, so the next one covers both periods.
func (m *sessionMeter) take(reading map[int]doorBytes) {
	if reading == nil {
		return
	}
	at := m.now()
	elapsed := at - m.lastReadingAt
	m.lastReadingAt = at

	var up, down int64
	for index, b := range reading {
		if b.up <= 0 && b.down <= 0 {
			continue
		}
		up += b.up
		down += b.down
		door := m.doors[index]
		if door == nil {
			door = &doorBytes{}
			m.doors[index] = door
		}
		door.up += b.up
		door.down += b.down
	}
	m.upTotal += up
	m.downTotal += down
	m.sinceReportUp += up
	m.sinceReportDown += down
	if m.firstDownMs == nil && down > 0 {
		first := at - m.startedAt
		m.firstDownMs = &first
	}

	// A reading long after the one before it spans a time the PC slept. Its
	// bytes count, but its speed and its silence say nothing about the
	// tunnel.
	if elapsed <= 0 || elapsed > m.settings.sampleMs*gapPeriods {
		m.endRun()
		return
	}
	m.samples++
	if m.busy(down, elapsed) {
		m.busySamples++
		m.keepSpeed(down * 8 / elapsed)
	}
	if up > 0 && down == 0 {
		m.stall(elapsed, at)
	} else {
		m.endRun()
	}
}

// busy reports whether down bytes in elapsed ms make a busy reading: at
// least the backend's busy bytes per period, or any byte down when it set
// none. Measured as a rate, so a short reading (one a report took) is held
// to the same bar as a full one.
func (m *sessionMeter) busy(down, elapsed int64) bool {
	if m.settings.busyBytes <= 0 {
		return down > 0
	}
	return down > 0 && down*m.settings.sampleMs >= m.settings.busyBytes*elapsed
}

func (m *sessionMeter) keepSpeed(kbps int64) {
	seen := m.busySeen
	m.busySeen++
	if seen%m.speedStride != 0 {
		return
	}
	m.speeds = append(m.speeds, kbps)
	if len(m.speeds) < maxSpeeds {
		return
	}
	kept := m.speeds[:0]
	for i, v := range m.speeds {
		if i%2 == 0 {
			kept = append(kept, v)
		}
	}
	m.speeds = kept
	m.speedStride *= 2
}

// stall adds a reading that sent data and got none back. A run of them is
// one stall once it lasts the backend's stall length; from then on its time
// counts as stalled, the part before the threshold included.
func (m *sessionMeter) stall(elapsed, at int64) {
	m.runMs += elapsed
	if m.runCounted {
		m.stalled += elapsed
		return
	}
	if m.runMs < m.settings.stallMs {
		return
	}
	m.runCounted = true
	m.stalls++
	// The part of the run inside this interval. A run that began before the
	// last heartbeat's report is counted where it reached the threshold, and
	// its earlier part stays out.
	m.stalled += min(m.runMs, at-m.intervalStartedAt)
}

func (m *sessionMeter) endRun() {
	m.runMs = 0
	m.runCounted = false
}

// report returns the bytes since the last report, which starts their count
// again. With beat (the app's heartbeat asked), it also returns the session
// block, which closes the interval:
//
//   - interval_ms: since the previous heartbeat's report, or since the core
//     started
//   - up_total, down_total: bytes since the core started
//   - samples, busy_samples: readings in the interval, and those that
//     brought down at least the busy bytes
//   - tput_med_kbps, tput_p90_kbps: the median and 90th percentile (nearest
//     rank) speed down of the busy readings, null with none
//   - stalls, stall_ms: runs of readings that sent data and got none back
//     for at least the stall length, and their time
//   - first_down_ms: from the core's start to the first reading with a byte
//     down, null until there is one. Only as sharp as the period.
//   - doors: [index, up, down] for each door that moved bytes in the
//     interval
func (m *sessionMeter) report(beat bool) (up, down int64, block map[string]any) {
	up, down = m.sinceReportUp, m.sinceReportDown
	m.sinceReportUp, m.sinceReportDown = 0, 0
	if !beat {
		return up, down, nil
	}

	at := m.now()
	sorted := slices.Clone(m.speeds)
	slices.Sort(sorted)
	indexes := make([]int, 0, len(m.doors))
	for i := range m.doors {
		indexes = append(indexes, i)
	}
	slices.Sort(indexes)
	doors := make([]any, 0, len(indexes))
	for _, i := range indexes {
		doors = append(doors, []int64{int64(i), m.doors[i].up, m.doors[i].down})
	}
	block = map[string]any{
		"interval_ms":   at - m.intervalStartedAt,
		"up_total":      m.upTotal,
		"down_total":    m.downTotal,
		"samples":       m.samples,
		"busy_samples":  m.busySamples,
		"tput_med_kbps": rank(sorted, 0.5),
		"tput_p90_kbps": rank(sorted, 0.9),
		"stalls":        m.stalls,
		"stall_ms":      m.stalled,
		"first_down_ms": m.firstDownMs,
		"doors":         doors,
	}

	m.intervalStartedAt = at
	m.samples, m.busySamples, m.stalls, m.stalled = 0, 0, 0, 0
	m.doors = map[int]*doorBytes{}
	m.speeds = nil
	m.speedStride, m.busySeen = 1, 0
	return up, down, block
}

// rank is the value at fraction of sorted by nearest rank, or nil when
// sorted is empty.
func rank(sorted []int64, fraction float64) *int64 {
	if len(sorted) == 0 {
		return nil
	}
	at := min(max(int(math.Ceil(fraction*float64(len(sorted)))), 1), len(sorted))
	v := sorted[at-1]
	return &v
}

// doorTraffic reads and resets the byte counters of every door, by the
// door's position: proxy@N is door N, and the one door of a tunnel without a
// group is "proxy", door 0. A group dials nothing itself, so its own
// counters, under "proxy" too, add nothing. direct and block are not the
// tunnel. What it takes is kept in tally too, which may be nil.
func doorTraffic(feature any, tally *byteTally) (map[int]doorBytes, bool) {
	if manager, isManager := feature.(stats.Manager); !isManager || manager == nil {
		return nil, false
	}
	out := map[int]doorBytes{}
	tally.lock()
	defer tally.unlock()
	visitDoorCounters(feature, func(index int, up bool, counter stats.Counter) {
		b := out[index]
		if up {
			b.up += counter.Set(0)
		} else {
			b.down += counter.Set(0)
		}
		out[index] = b
	})
	for index, b := range out {
		tally.addLocked(index, b)
	}
	return out, true
}

// visitDoorCounters calls visit for every byte counter of a door, with the
// door's position and whether the counter counts bytes up (see
// doorTraffic).
func visitDoorCounters(feature any, visit func(index int, up bool, counter stats.Counter)) {
	manager, isManager := feature.(stats.Manager)
	if !isManager || manager == nil {
		return
	}
	manager.VisitCounters(func(name string, counter stats.Counter) bool {
		parts := strings.Split(name, ">>>")
		if len(parts) != 4 || parts[0] != "outbound" || !strings.HasPrefix(parts[1], config.ProxyTag) {
			return true
		}
		index, ok := config.MemberIndex(parts[1])
		if !ok {
			index = 0
		}
		switch parts[3] {
		case "uplink":
			visit(index, true, counter)
		case "downlink":
			visit(index, false, counter)
		}
		return true
	})
}

// session takes the readings of one tunnel, from the moment its core
// started, on a timer of its own. Its methods are safe on a nil *session,
// which is a tunnel without readings.
type session struct {
	inst *core.Instance
	// tally keeps what the readings take from the counters (byteTally).
	tally *byteTally

	mu    sync.Mutex
	meter *sessionMeter

	stop chan struct{}
	done chan struct{}
}

// startSession starts the readings of inst, or returns nil when settings
// is nil. What they take from the counters is kept in tally too.
func startSession(inst *core.Instance, settings *sessionSettings, tally *byteTally) *session {
	if settings == nil {
		return nil
	}
	base := time.Now()
	s := &session{
		inst:  inst,
		tally: tally,
		meter: newSessionMeter(*settings, func() int64 { return time.Since(base).Milliseconds() }),
		stop:  make(chan struct{}),
		done:  make(chan struct{}),
	}
	go s.run(time.Duration(settings.sampleMs) * time.Millisecond)
	return s
}

func (s *session) run(every time.Duration) {
	defer close(s.done)
	ticker := time.NewTicker(every)
	defer ticker.Stop()
	for {
		select {
		case <-s.stop:
			return
		case <-ticker.C:
			s.mu.Lock()
			s.readLocked()
			s.mu.Unlock()
		}
	}
}

// readLocked takes one reading. s.mu must be held, so a reading and a
// report never split the counters between them.
func (s *session) readLocked() {
	reading, ok := doorTraffic(s.inst.GetFeature(stats.ManagerType()), s.tally)
	if !ok {
		reading = nil
	}
	s.meter.take(reading)
}

// report is what the app is handed when it asks for the bytes: a fresh
// reading first when one is due, then the meter's report.
func (s *session) report(beat bool) (up, down int64, block map[string]any) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.meter.readingDue() {
		s.readLocked()
	}
	return s.meter.report(beat)
}

// close stops the readings.
func (s *session) close() {
	if s == nil {
		return
	}
	close(s.stop)
	<-s.done
}
