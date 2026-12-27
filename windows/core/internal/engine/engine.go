// Package engine runs the tunnel: one Xray instance that carries the PC's
// traffic, and short-lived ones that check doors.
//
// A connect follows Android's order. The doors start in an instance that
// captures nothing, a request is fetched through them, and only when that
// works does the TUN inbound go in and the PC's traffic move to the tunnel.
// A door can accept a connection and forward nothing, and a user should not
// lose their connection to find that out.
package engine

import (
	"context"
	"errors"
	"fmt"
	"runtime/debug"
	"sync"
	"syscall"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// State is where the tunnel is. The strings are the ones the app's status
// stream carries on every platform (lib/services/vpn_service.dart).
type State string

const (
	Disconnected  State = "disconnected"
	Connecting    State = "connecting"
	Connected     State = "connected"
	Disconnecting State = "disconnecting"
	Failed        State = "failed"
)

// Reasons a tunnel failed to start or went down, in Status.Reason.
const (
	// ReasonConfig: the request could not be turned into a configuration.
	ReasonConfig = "config"
	// ReasonStart: the core refused the configuration.
	ReasonStart = "start"
	// ReasonVerify: the doors started but nothing came back through them.
	ReasonVerify = "verify"
	// ReasonAdapter: the Wintun adapter or its routes could not be set up.
	ReasonAdapter = "adapter"
	// ReasonKilled: the service stopped while the tunnel was up. Android
	// uses the same word when the system kills its tunnel.
	ReasonKilled = "killed"
	// ReasonSignedOut: no one was signed in to Windows any more, as when it
	// shuts down with Fast Startup (SignedOut).
	ReasonSignedOut = "signed_out"
	// ReasonUserStop: the person stopped the tunnel in the app (UserStop).
	// Only the end kept for the app's next launch (Runs) says it; the
	// status says no more than a disconnect. Android says the same word
	// for a stop from its notification.
	ReasonUserStop = "user_stop"
)

// Status is the tunnel's state, numbered so a watcher can ask for anything
// newer than what it has.
type Status struct {
	Seq    uint64 `json:"seq"`
	State  State  `json:"state"`
	Reason string `json:"reason,omitempty"`
	// Error is the failure in the core's words, for logs and diagnostics.
	Error string `json:"error,omitempty"`
	// Since is when the tunnel entered this state, in Unix milliseconds.
	Since int64 `json:"since"`
	// Doors is how many doors the running tunnel holds.
	Doors int `json:"doors,omitempty"`
	// VerifyEnd is what the doors had carried when a start failed with
	// ReasonVerify, and nil otherwise. It is for the agent, which reports
	// that failure, and it is in no answer to the app or the status page.
	VerifyEnd *VerifyEnd `json:"-"`
}

// VerifyEnd is what the doors of a start had carried when nothing answered
// through them, read before they closed.
type VerifyEnd struct {
	// Down is the bytes that came back through all the doors together
	// since they started, the group's own probes of the standby doors
	// included, or -1 when the counters cannot be read. It is not the count
	// of Door alone.
	Down int64
	// Door is the position in the connect request of the door in use (0 is
	// its link), or -1 when the core cannot say.
	Door int
}

// Binder keeps the core's own connections on the physical network while the
// PC's traffic goes to the tunnel, so that the core does not dial its doors
// through itself.
type Binder interface {
	// SetActive turns binding on while a tunnel is starting or up.
	SetActive(active bool)
	// Control is the dialer hook that binds one socket.
	Control(network, address string, c syscall.RawConn) error
	// Network names the kind of network the core dials over: "wifi",
	// "ethernet", "mobile", "other", or "" when unknown.
	Network() string
}

// Guard puts the system's own rules around a capturing tunnel once its
// adapter is up, and returns what takes them away. On Windows these are the
// filters of internal/firewall (SystemGuard). A tunnel whose guard fails
// still runs, without them, and the log says so.
type Guard func(adapter config.AdapterSpec) (release func(), err error)

// Host does what the system needs around a capturing tunnel that the core's
// TUN inbound does not do itself. On macOS it points the system's resolvers
// at the tunnel and refuses IPv6 (host_darwin.go); Windows and the router
// have none.
type Host interface {
	// Up runs once the TUN inbound is in, before the tunnel is reported
	// connected, with the resolvers the tunnel carries. It runs again when
	// the network changes, so it must be safe to repeat.
	Up(dns []string) error
	// Down undoes Up. It runs whenever a capturing tunnel ends or fails, and
	// once when the core starts, for whatever a killed run left behind. With
	// nothing to undo it does nothing.
	Down() error
}

// Runs keeps each tunnel that comes up and how it ended, for an app that was
// not there to see it. The desktop service keeps them in internal/tunnelend.
// Each call comes under the engine's lock, before any watcher hears of the
// change, so what it keeps is there by the time the app asks.
type Runs interface {
	// Up: a tunnel came up.
	Up()
	// Ended: the tunnel that came up ended, for reason, "" for a disconnect
	// that gave none.
	Ended(reason string)
	// Replaced: a connect replaced it. The app that sent the connect files
	// its end itself.
	Replaced()
}

// Options configure an Engine.
type Options struct {
	// Capture adds the TUN inbound once a door works. Without it the tunnel
	// only dials, which is how the core is exercised away from Windows.
	Capture bool
	// Resolve looks door host names up before the tunnel exists.
	Resolve config.Resolver
	// Binder is nil where nothing needs binding.
	Binder Binder
	// Guard is nil where the tunnel needs no rules of the system's.
	Guard Guard
	// Host is nil where the TUN inbound does everything itself.
	Host Host
	Logs *LogSink
	// VerifyURLs are fetched through the doors, in order, until one answers.
	VerifyURLs []string
	// VerifyTimeout bounds each of them. The app gives a whole connect 20
	// seconds before it calls the attempt failed.
	VerifyTimeout time.Duration
	// PingURL is what a door check fetches. Android's default, the group's
	// probe URL, when empty.
	PingURL string
	// Adapter returns the TUN interface Capture adds, asked at each connect:
	// config.Adapter, the Wintun one, when nil.
	Adapter func() config.AdapterSpec
	// SelfCheckURL is what the tunnel's own check fetches (SelfCheck):
	// SelfCheckURL when empty.
	SelfCheckURL string
	// Runs is nil where nothing keeps the tunnel's ends.
	Runs Runs
	// Clock is the time the tunnel's own check reads, and so AppAsked:
	// time.Now when nil. Tests move it.
	Clock func() time.Time
}

// Engine is the tunnel. It is safe for concurrent use.
type Engine struct {
	opts Options

	mu      sync.Mutex
	status  Status
	changed chan struct{}
	inst    *core.Instance
	doors   []string
	// session takes inst's session readings, and back makes its move back
	// to our own doors; either is nil when the connect asked for none.
	session *session
	back    *moveBack
	// tally keeps what the readers took from inst's counters, and watch is
	// the tunnel's own check (SelfCheck). runCtx ends when inst stops or is
	// replaced.
	tally  *byteTally
	watch  *selfWatch
	runCtx context.Context
	// downBeforeUp is the bytes the doors had brought back when the tunnel
	// came up: the engine's own check of them.
	downBeforeUp int64
	// release takes away what the Guard put around inst.
	release func()
	// held is a tunnel Prepare started, waiting for Attach.
	held *prepared
	// closesCopy is whether the core of the running tunnel took the copy
	// of the descriptor Attach gave it, to close it itself; tunCopy is the
	// copy's number, or -1. The tests read them.
	closesCopy bool
	tunCopy    int
	// done closes when the latest attempt's goroutine has finished.
	done    chan struct{}
	attempt uint64
	cancel  context.CancelFunc
	// dns is what the running tunnel gave Host.Up, for NetworkChanged.
	dns []string
}

// New returns an engine with no tunnel.
func New(opts Options) *Engine {
	if len(opts.VerifyURLs) == 0 {
		opts.VerifyURLs = []string{config.ProbeURL, config.FallbackProbeURL}
	}
	if opts.VerifyTimeout <= 0 {
		opts.VerifyTimeout = 5 * time.Second
	}
	if opts.PingURL == "" {
		opts.PingURL = config.ProbeURL
	}
	if opts.SelfCheckURL == "" {
		opts.SelfCheckURL = SelfCheckURL
	}
	if opts.Logs == nil {
		opts.Logs = NewLogSink(nil, false)
	}
	if opts.Clock == nil {
		opts.Clock = time.Now
	}
	return &Engine{
		opts:    opts,
		status:  Status{State: Disconnected, Since: time.Now().UnixMilli()},
		changed: make(chan struct{}),
	}
}

// adapter is the TUN interface this engine captures with.
func (e *Engine) adapter() config.AdapterSpec {
	if e.opts.Adapter != nil {
		return e.opts.Adapter()
	}
	return config.Adapter
}

// Status returns the tunnel's current status.
func (e *Engine) Status() Status {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.status
}

// Watch returns the status once it is newer than after, or the current one
// when ctx ends first. The app holds one Watch open at a time, which is how
// a status change reaches it without polling.
func (e *Engine) Watch(ctx context.Context, after uint64) Status {
	for {
		e.mu.Lock()
		st, changed := e.status, e.changed
		e.mu.Unlock()
		if st.Seq > after {
			return st
		}
		select {
		case <-changed:
		case <-ctx.Done():
			return st
		}
	}
}

// setLocked moves to a new state and wakes every watcher. e.mu must be held.
func (e *Engine) setLocked(state State, reason, errText string) {
	e.endLocked(state, reason, errText, reason)
}

// endLocked is setLocked with ended, the word Runs keeps for a tunnel that
// ends here, when it is not the status's reason (UserStop). e.mu must be
// held.
func (e *Engine) endLocked(state State, reason, errText, ended string) {
	e.status = Status{
		Seq:    e.status.Seq + 1,
		State:  state,
		Reason: reason,
		Error:  errText,
		Since:  time.Now().UnixMilli(),
		Doors:  len(e.doors),
	}
	if state != Connected {
		e.status.Doors = 0
	}
	// Under the lock, so no watcher reads the change before the end is
	// kept: the app marks the ends it saw when it hears the tunnel is down,
	// and an end kept after that would be filed again at its next launch.
	if r := e.opts.Runs; r != nil {
		switch state {
		case Connected:
			r.Up()
		case Connecting:
			r.Replaced()
		case Disconnected, Failed:
			r.Ended(ended)
		}
	}
	close(e.changed)
	e.changed = make(chan struct{})

	// The core's sockets are bound to the physical network from the moment
	// a capturing tunnel starts dialling: a door connection opened before
	// the routes moved, and reused after, would otherwise loop into the
	// tunnel it carries.
	if e.opts.Binder != nil && e.opts.Capture {
		e.opts.Binder.SetActive(state == Connecting || state == Connected)
	}
	e.opts.Logs.Printf("[engine] %s %s %s", state, reason, errText)
}

// Connect starts a tunnel through req's doors, replacing any running one.
// It returns once the attempt has started; the outcome arrives as a status
// change. A link that cannot be read is refused at once.
//
// Connect is Prepare and Attach in one attempt: the doors start and are
// checked, then, when the engine captures, the TUN inbound goes in and
// makes its own adapter. The iOS extension calls the two steps itself,
// because there the interface belongs to NetworkExtension and the
// extension sets it up between the two.
func (e *Engine) Connect(req config.Request) (Status, error) {
	st, _, _, err := e.begin(req, true)
	return st, err
}

// Prepare is the first half of Connect: it starts req's doors with nothing
// captured and fetches through them, replacing any running tunnel. It
// waits for that to end and returns the status of its own attempt.
// Connecting means the doors answered and Attach finishes the start.
// Failed carries the reason. When a disconnect or another connect came in
// meanwhile, the attempt is gone, and Prepare returns CodeNotConnected
// rather than the status of whatever replaced it. The attempt's own limits
// bound the wait: 8 seconds of lookups, then one fetch for each verify URL.
func (e *Engine) Prepare(req config.Request) (Status, error) {
	_, id, done, err := e.begin(req, false)
	if err != nil {
		return e.Status(), err
	}
	<-done
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.attempt != id {
		return e.status, control.Errorf(control.CodeNotConnected, "this start was stopped or replaced before its doors were ready")
	}
	return e.status, nil
}

// Attach is the second half of Connect, after Prepare: the TUN inbound goes
// in on fd, the file descriptor of the utun interface that
// NetworkExtension made, and the tunnel is reported connected.
//
// The inbound gets a copy of fd (dup) and closes the copy when the tunnel
// closes, which ends its read loop (ios/core/patches). fd itself stays the
// caller's. Without the copy, a closed tunnel would leave the descriptor
// in a Go file whose finalizer closes it later, when NetworkExtension may
// have given the same number to the next tunnel.
//
// It returns an error when no prepared tunnel is waiting, or when the
// inbound did not start, which also leaves the tunnel Failed with
// ReasonAdapter. An engine that does not capture adds no inbound and only
// reports the tunnel connected. A panic on the way is an error too, and
// what the start had made is closed (cleanUp).
func (e *Engine) Attach(fd int) (st Status, err error) {
	if fd < 0 {
		return e.Status(), control.Errorf(control.CodeBadRequest, "no file descriptor")
	}
	e.mu.Lock()
	p := e.held
	e.held = nil
	e.mu.Unlock()
	if p == nil {
		return e.Status(), control.Errorf(control.CodeNotConnected, "no tunnel is waiting for its interface")
	}
	run := &attemptRun{id: p.id, p: p, reason: ReasonAdapter}
	defer func() {
		if r := recover(); r != nil {
			e.cleanUp(run, r)
			st, err = e.Status(), control.Errorf(control.CodeStartFailed, "internal error: %v", r)
		}
	}()
	if err := e.attach(run, fd); err != nil {
		return e.Status(), control.Errorf(control.CodeStartFailed, "%v", err)
	}
	return e.Status(), nil
}

// errStopped is an attempt that a disconnect or another connect replaced.
var errStopped = errors.New("the start was stopped or replaced")

// prepared is a tunnel whose doors answered, before anything is captured.
type prepared struct {
	// id is the attempt that started it, and ctx ends with that attempt.
	id    uint64
	ctx   context.Context
	inst  *core.Instance
	built *config.Built
	sess  *session
	// tally keeps what the readers take from inst's counters (byteTally).
	tally *byteTally
	// adapter is the TUN interface built was made for.
	adapter config.AdapterSpec
	// closesCopy and tunCopy: see Engine.
	closesCopy bool
	tunCopy    int
}

// close stops the readings and closes the instance. A nil p does nothing,
// and so does a second close.
func (p *prepared) close() {
	if p == nil {
		return
	}
	p.sess.close()
	p.sess = nil
	if p.inst != nil {
		_ = p.inst.Close()
		p.inst = nil
	}
}

// verifyEnd reads what p's doors have carried and which one is in use. The
// counters are read, not reset, and nothing here waits.
func (p *prepared) verifyEnd() *VerifyEnd {
	end := &VerifyEnd{Down: -1, Door: -1}
	feature := p.inst.GetFeature(stats.ManagerType())
	if manager, ok := feature.(stats.Manager); ok && manager != nil {
		end.Down = downOf(p.tally.total(feature))
	}
	if tag := doorInUse(p.built.Doors); tag == "" {
		// A door alone is always the request's link (config.addDoors).
		end.Door = 0
	} else if i, ok := config.MemberIndex(tag); ok {
		end.Door = i
	}
	return end
}

// attemptRun is what one attempt has started and not yet handed on, so
// that cleanUp can close it after a panic. Each step records what it
// starts, and clears what it hands to the engine (hold, commit) or closes
// itself.
type attemptRun struct {
	id uint64
	// p is the doors' instance and readings, from the moment the instance
	// starts.
	p *prepared
	// release takes away what the Guard put around the tunnel.
	release func()
	// reason is the step the attempt is in, for the failure a panic
	// reports: ReasonConfig while the doors start, ReasonAdapter from the
	// TUN inbound on.
	reason string
}

// begin starts an attempt, replacing whatever runs or is starting. With
// attach the attempt goes on to Attach's step by itself, with an adapter
// the inbound makes; without it, the prepared tunnel is held for Attach.
// id is the attempt's number, and done closes when its goroutine has
// finished.
func (e *Engine) begin(req config.Request, attach bool) (st Status, id uint64, done chan struct{}, err error) {
	if _, err := config.Ping(req.Link); err != nil {
		return e.Status(), 0, nil, control.Errorf(control.CodeInvalidLink, "%v", err)
	}

	e.mu.Lock()
	if e.cancel != nil {
		e.cancel()
	}
	old, oldRelease, oldExtras, oldHeld := e.inst, e.release, e.takeExtrasLocked(), e.held
	e.inst, e.doors, e.release, e.held = nil, nil, nil, nil
	prev := e.done
	done = make(chan struct{})
	e.done = done
	e.attempt++
	id = e.attempt
	ctx, cancel := context.WithCancel(context.Background())
	e.cancel = cancel
	e.setLocked(Connecting, "", "")
	st = e.status
	e.mu.Unlock()

	go func() {
		run := &attemptRun{id: id, reason: ReasonConfig}
		defer close(done)
		defer e.recoverAttempt(run)
		// An attempt still starting goes first, then the old tunnel: both
		// may hold the adapter's name, and the new one is created with the
		// same name. A cancelled attempt ends within its current step.
		if prev != nil {
			<-prev
		}
		oldExtras()
		oldHeld.close()
		if old != nil {
			_ = old.Close()
		}
		if oldRelease != nil {
			oldRelease()
		}
		if !e.prepare(ctx, req, run) {
			return
		}
		if attach {
			_ = e.attach(run, -1)
		} else {
			e.hold(run)
		}
	}()
	return st, id, done, nil
}

// testHookPrepared runs once an attempt's doors have started, before they
// are checked. Only tests set it, to make an attempt panic there.
var testHookPrepared func(p *prepared)

// recoverAttempt turns a panic in an attempt into a failed start, so that
// a bug in the configuration builder costs the attempt and not the
// process. On iOS the process is the whole extension, and on Windows the
// service. It must be deferred in the attempt's goroutine.
func (e *Engine) recoverAttempt(run *attemptRun) {
	if r := recover(); r != nil {
		e.cleanUp(run, r)
	}
}

// cleanUp closes what run had started when a panic r stopped it, and
// reports the attempt failed. Before the panic was recovered, the service
// or the extension ended, and the process going took everything with it.
// Now the process stays, so nothing the attempt made may keep running:
// not the doors' instance, not the TUN inbound in it (which closes the
// adapter, or on iOS the copy of the descriptor), and not the Guard's
// filters. A tunnel the attempt had already made the running one is taken
// back too, and failAttempt undoes Host.Up, so that a tunnel reported
// failed does not still capture the system's traffic.
func (e *Engine) cleanUp(run *attemptRun, r any) {
	e.opts.Logs.Printf("[engine] the connect stopped on a bug: %v\n%s", r, debug.Stack())
	e.mu.Lock()
	var inst *core.Instance
	var release func()
	extras := func() {}
	var held *prepared
	if e.attempt == run.id {
		inst, release, extras = e.inst, e.release, e.takeExtrasLocked()
		e.inst, e.doors, e.release = nil, nil, nil
		if e.held != nil && e.held.id == run.id {
			held, e.held = e.held, nil
		}
	}
	e.mu.Unlock()

	extras()
	held.close()
	run.p.close()
	if inst != nil {
		_ = inst.Close()
	}
	for _, f := range []func(){run.release, release} {
		if f != nil {
			f()
		}
	}
	run.p, run.release = nil, nil
	e.failAttempt(run.id, run.reason, fmt.Errorf("internal error: %v", r))
}

// failAttempt reports attempt id as failed, unless a newer one replaced it.
func (e *Engine) failAttempt(id uint64, reason string, err error) {
	e.failWith(id, reason, err, nil)
}

// failWith is failAttempt with what the doors had carried (VerifyEnd).
func (e *Engine) failWith(id uint64, reason string, err error, end *VerifyEnd) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.attempt == id {
		// A connect that replaced a running tunnel leaves what its Host.Up
		// did; with no tunnel now, that goes too.
		e.hostDownLocked()
		e.setLocked(Failed, reason, err.Error())
		// Still under the lock, so a watcher reads it with the failure.
		e.status.VerifyEnd = end
	}
}

// prepare builds req's configuration, starts its doors with nothing
// captured and fetches through them, leaving the started tunnel in run.p.
// It returns false when the attempt failed, which it has reported, or was
// replaced.
func (e *Engine) prepare(ctx context.Context, req config.Request, run *attemptRun) bool {
	id := run.id
	adapter := e.adapter()
	build := func(req config.Request) (*config.Built, error) {
		resolveCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
		defer cancel()
		return config.BuildWith(resolveCtx, req, e.opts.Resolve, adapter)
	}
	built, err := build(req)
	if err != nil {
		e.failAttempt(id, ReasonConfig, err)
		return false
	}
	for i, why := range built.Skipped {
		e.opts.Logs.Printf("[engine] door %d left out: %s", i, why)
	}
	for i, why := range built.OutboundsUnused {
		e.opts.Logs.Printf("[engine] door %d dialled from its link, the backend's outbound cannot be used: %s", i, why)
	}

	// The configurations to start, in Android's order (service/CoreStart.kt):
	// as built; when the core refuses the backend's door outbounds, the same
	// doors from their links; when it refuses the group, the chosen door
	// alone from its link. Both are newer than the one door's link, so
	// neither may cost the user the connection the link gives.
	grouped := len(built.Doors) > 1
	inst, err := startInstance(built.Config)
	if err != nil && built.DoorOutbounds {
		e.opts.Logs.Printf("[engine] the backend's door outbounds did not start, connecting through the links: %v", err)
		links := req
		links.DoorOutbounds = nil
		var again *config.Built
		if again, err = build(links); err == nil {
			built = again
			inst, err = startInstance(built.Config)
		}
	}
	if err != nil && grouped {
		e.opts.Logs.Printf("[engine] door group refused, trying the chosen door alone: %v", err)
		single := config.Request{Link: req.Link, DNS: req.DNS, BlockAdult: req.BlockAdult, DirectCountry: req.DirectCountry}
		var again *config.Built
		if again, err = build(single); err == nil {
			built = again
			inst, err = startInstance(built.Config)
		}
	}
	if err != nil {
		e.failAttempt(id, ReasonStart, err)
		return false
	}
	p := &prepared{id: id, ctx: ctx, inst: inst, built: built, adapter: adapter, tunCopy: -1, tally: newByteTally()}
	run.p = p
	// The readings start with the core, as on Android, so the first byte
	// down is timed from the start.
	p.sess = startSession(inst, sessionSettingsOf(req), p.tally)
	if testHookPrepared != nil {
		testHookPrepared(p)
	}

	took, err := verify(ctx, inst, e.opts.VerifyURLs, e.opts.VerifyTimeout)
	if err != nil {
		// Read first: closing the doors ends the counters and the group.
		end := p.verifyEnd()
		p.close()
		run.p = nil
		e.failWith(id, ReasonVerify, err, end)
		return false
	}
	e.opts.Logs.Printf("[engine] doors answered in %v", took.Round(time.Millisecond))
	return true
}

// hold keeps run's tunnel for Attach, unless its attempt was replaced
// meanwhile.
func (e *Engine) hold(run *attemptRun) {
	p := run.p
	run.p = nil
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.attempt != p.id {
		p.close()
		return
	}
	e.held = p
	e.opts.Logs.Printf("[engine] doors ready; waiting for the tunnel interface")
}

// attach adds the TUN inbound to run's tunnel when the engine captures, on
// the descriptor fd, or with fd < 0 on an adapter the inbound makes
// itself, and then reports the tunnel connected. It owns run's tunnel: on
// a failure it is closed, and a failure to add the inbound is reported as
// ReasonAdapter.
func (e *Engine) attach(run *attemptRun, fd int) error {
	p := run.p
	run.reason = ReasonAdapter
	if e.opts.Capture {
		if p.ctx.Err() != nil {
			// Replaced or disconnected while the doors were checked: no
			// adapter for an attempt nobody waits for.
			p.close()
			run.p = nil
			return errStopped
		}
		var err error
		if fd >= 0 {
			if p.tunCopy, p.closesCopy, err = addTunInbound(p.inst, p.built.Tun, fd); err == nil && !p.closesCopy {
				e.opts.Logs.Printf("[engine] this core does not close its copy of the tunnel's descriptor; build it with ios/core/build.sh")
			}
		} else {
			err = e.addAdapter(p)
		}
		if err != nil {
			p.close()
			run.p = nil
			e.failAttempt(p.id, ReasonAdapter, err)
			return err
		}
		if e.opts.Guard != nil {
			release, err := e.opts.Guard(p.adapter)
			if err != nil {
				release = nil
				e.opts.Logs.Printf("[engine] the tunnel runs without its filters: %v", err)
			}
			run.release = release
		}
	}
	return e.commit(run)
}

// commit makes run's tunnel the running one and reports it connected,
// unless its attempt was replaced meanwhile.
func (e *Engine) commit(run *attemptRun) error {
	p, release := run.p, run.release
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.attempt != p.id {
		// Disconnected or replaced while starting.
		run.p, run.release = nil, nil
		p.close()
		if release != nil {
			release()
		}
		return errStopped
	}
	// Under the lock, so a disconnect cannot run its Host.Down before this
	// Up and leave the system pointed at a tunnel that is gone.
	if e.opts.Capture && e.opts.Host != nil {
		var dns []string
		if tun, ok := p.built.Tun.Settings.(xray.TunSettings); ok {
			dns = tun.DNS
		}
		// A tunnel without them still carries traffic, so this is no
		// failure; the log says what is missing.
		if err := e.opts.Host.Up(dns); err != nil {
			e.opts.Logs.Printf("[engine] the system could not be set up for the tunnel: %v", err)
		}
		e.dns = dns
	}
	// The engine owns the tunnel from here: cleanUp takes it back from
	// e.inst, not from run.
	e.inst, e.doors, e.release = p.inst, p.built.Doors, release
	e.session, e.closesCopy, e.tunCopy = p.sess, p.closesCopy, p.tunCopy
	e.tally, e.runCtx = p.tally, p.ctx
	carried := p.tally.total(p.inst.GetFeature(stats.ManagerType()))
	e.watch = newSelfWatch(e.opts.Clock, carried)
	e.downBeforeUp = downOf(carried)
	run.p, run.release = nil, nil
	if len(p.built.Doors) > 1 {
		e.back = startMoveBack(p.built.MoveBack, e.opts.Logs)
	}
	e.setLocked(Connected, "", "")
	return nil
}

// takeExtrasLocked hands over what runs beside the tunnel's instance, the
// readings and the move back, and returns what stops them, to be called
// before the instance closes. e.mu must be held.
func (e *Engine) takeExtrasLocked() func() {
	sess, back := e.session, e.back
	e.session, e.back = nil, nil
	e.tally, e.watch, e.runCtx = nil, nil, nil
	return func() {
		back.close()
		sess.close()
	}
}

// hostDownLocked undoes Host.Up. e.mu must be held.
func (e *Engine) hostDownLocked() {
	if !e.opts.Capture || e.opts.Host == nil {
		return
	}
	e.dns = nil
	if err := e.opts.Host.Down(); err != nil {
		e.opts.Logs.Printf("[engine] the system could not be put back after the tunnel: %v", err)
	}
}

// Disconnect closes the tunnel, or abandons one that is starting. Closing
// the instance removes the adapter, and the routes go with it.
func (e *Engine) Disconnect() Status {
	return e.stop("", "")
}

// UserStop is Disconnect for the person's own stop in the app. The status
// is Disconnect's, and the end Runs keeps says ReasonUserStop: closing the
// window quits the app, so when it closed before the stop finished, its
// next launch files the end as the person's own stop, not as a drop.
func (e *Engine) UserStop() Status {
	return e.stop("", ReasonUserStop)
}

// Close is Disconnect for the service stopping: a tunnel that was up is
// reported as killed, which the app reports as a drop.
func (e *Engine) Close() Status {
	return e.stop(ReasonKilled, ReasonKilled)
}

// SignedOut is Disconnect for the service finding no one signed in to the
// PC: a tunnel that was up is reported with ReasonSignedOut. Windows' Shut
// down with Fast Startup signs everyone out and hibernates the service
// with its tunnel, so without this the tunnel was still up on the next
// start, its time counted from the day before. An engine with no tunnel
// starting or up is left as it is.
func (e *Engine) SignedOut() Status {
	if st := e.Status(); st.State != Connecting && st.State != Connected {
		return st
	}
	return e.stop(ReasonSignedOut, ReasonSignedOut)
}

// stop closes the tunnel. reason is what the status says of a tunnel that
// was up, and ended the word Runs keeps for its end.
func (e *Engine) stop(reason, ended string) Status {
	e.mu.Lock()
	if e.cancel != nil {
		e.cancel()
		e.cancel = nil
	}
	e.attempt++
	inst, release, extras, held := e.inst, e.release, e.takeExtrasLocked(), e.held
	wasUp := inst != nil
	e.inst, e.doors, e.release, e.held = nil, nil, nil, nil
	if inst != nil {
		e.setLocked(Disconnecting, "", "")
	}
	e.mu.Unlock()

	// The filters go after the adapter, so nothing is sent around the
	// tunnel while it is still there.
	extras()
	held.close()
	if inst != nil {
		_ = inst.Close()
	}
	if release != nil {
		release()
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	// Whether or not a tunnel was up: a connect that replaced one and was
	// still starting leaves what the old one's Host.Up did.
	e.hostDownLocked()
	if !wasUp {
		reason, ended = "", ""
	}
	if e.status.State != Disconnected || reason != "" {
		e.endLocked(Disconnected, reason, "", ended)
	}
	return e.status
}

// NetworkChanged tells a door group to measure its doors again: what it knew
// about them on the previous network no longer applies. Android does the
// same when the phone moves to another network.
//
// While a tunnel is up, it also closes the TCP connections the core opened
// on a network the system no longer sends them to (closeLeftBehind), so
// their applications connect again on the new one rather than wait for a
// timeout. With one door, that is every such connection, the door's and
// direct traffic's. With a door group, only direct traffic's: the group's
// own connections are left to the group. Connections still on the
// network the system uses are left alone, so a call when nothing moved (a
// wake, a second reading of the same network) closes nothing.
//
// Host.Up runs again too: on macOS a network that appears while the tunnel
// is up (an iPhone over USB, a new adapter) is a network service whose
// resolvers have not been pointed at the tunnel yet.
//
// The connections are listed by the engine's dialer, which the iOS binding
// and the desktop service put in place (InstallNAT64, InstallDoorTrace).
// Without it nothing is closed.
func (e *Engine) NetworkChanged() {
	e.mu.Lock()
	up := e.inst != nil
	group := up && len(e.doors) > 1
	if up && e.opts.Capture && e.opts.Host != nil {
		if err := e.opts.Host.Up(e.dns); err != nil {
			e.opts.Logs.Printf("[engine] the new network could not be set up for the tunnel: %v", err)
		}
	}
	e.mu.Unlock()
	if !up {
		return
	}
	if n := closeLeftBehind(e.opts.Binder, group); n > 0 {
		e.opts.Logs.Printf("[engine] closed %d connections left on the previous network", n)
	}
	if group {
		autoselect.KickAll()
	}
}

// tunnel is what runs while the tunnel is up.
type tunnel struct {
	inst     *core.Instance
	doors    []string
	session  *session
	moveBack *moveBack
	tally    *byteTally
	watch    *selfWatch
	// ctx ends when the tunnel stops or is replaced.
	ctx context.Context
	// downBeforeUp: see Engine.
	downBeforeUp int64
}

// running returns the tunnel, with a nil instance when it is not up.
func (e *Engine) running() tunnel {
	e.mu.Lock()
	defer e.mu.Unlock()
	return tunnel{
		inst: e.inst, doors: e.doors, session: e.session, moveBack: e.back,
		tally: e.tally, watch: e.watch, ctx: e.runCtx, downBeforeUp: e.downBeforeUp,
	}
}

// ErrNotConnected is returned by calls that need a running tunnel.
var ErrNotConnected = errors.New("no tunnel is up")
