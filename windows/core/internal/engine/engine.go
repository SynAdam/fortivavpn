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
	"sync"
	"syscall"
	"time"

	"github.com/xtls/xray-core/core"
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
	// release takes away what the Guard put around inst.
	release func()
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
	if opts.Logs == nil {
		opts.Logs = NewLogSink(nil, false)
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
func (e *Engine) Connect(req config.Request) (Status, error) {
	if _, err := config.Ping(req.Link); err != nil {
		return e.Status(), control.Errorf(control.CodeInvalidLink, "%v", err)
	}

	e.mu.Lock()
	if e.cancel != nil {
		e.cancel()
	}
	old, oldRelease, oldExtras := e.inst, e.release, e.takeExtrasLocked()
	e.inst, e.doors, e.release = nil, nil, nil
	prev, done := e.done, make(chan struct{})
	e.done = done
	e.attempt++
	id := e.attempt
	ctx, cancel := context.WithCancel(context.Background())
	e.cancel = cancel
	e.setLocked(Connecting, "", "")
	st := e.status
	e.mu.Unlock()

	go func() {
		defer close(done)
		// An attempt still starting goes first, then the old tunnel: both
		// may hold the adapter's name, and the new one is created with the
		// same name. A cancelled attempt ends within its current step.
		if prev != nil {
			<-prev
		}
		oldExtras()
		if old != nil {
			_ = old.Close()
		}
		if oldRelease != nil {
			oldRelease()
		}
		e.run(ctx, id, req)
	}()
	return st, nil
}

func (e *Engine) run(ctx context.Context, id uint64, req config.Request) {
	fail := func(reason string, err error) {
		e.mu.Lock()
		defer e.mu.Unlock()
		if e.attempt == id {
			// A connect that replaced a running tunnel leaves what its Host.Up
			// did; with no tunnel now, that goes too.
			e.hostDownLocked()
			e.setLocked(Failed, reason, err.Error())
		}
	}

	adapter := e.adapter()
	build := func(req config.Request) (*config.Built, error) {
		resolveCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
		defer cancel()
		return config.BuildWith(resolveCtx, req, e.opts.Resolve, adapter)
	}
	built, err := build(req)
	if err != nil {
		fail(ReasonConfig, err)
		return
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
		single := config.Request{Link: req.Link, DNS: req.DNS, BlockAdult: req.BlockAdult}
		var again *config.Built
		if again, err = build(single); err == nil {
			built = again
			inst, err = startInstance(built.Config)
		}
	}
	if err != nil {
		fail(ReasonStart, err)
		return
	}
	// The readings start with the core, as on Android, so the first byte
	// down is timed from the start.
	sess := startSession(inst, sessionSettingsOf(req))

	took, err := verify(ctx, inst, e.opts.VerifyURLs, e.opts.VerifyTimeout)
	if err != nil {
		sess.close()
		_ = inst.Close()
		fail(ReasonVerify, err)
		return
	}
	e.opts.Logs.Printf("[engine] doors answered in %v", took.Round(time.Millisecond))

	var release func()
	if e.opts.Capture {
		if ctx.Err() != nil {
			// Replaced or disconnected while the doors were checked: no
			// adapter for an attempt nobody waits for.
			sess.close()
			_ = inst.Close()
			return
		}
		if err := addInbound(inst, built.Tun); err != nil {
			sess.close()
			_ = inst.Close()
			fail(ReasonAdapter, err)
			return
		}
		if e.opts.Guard != nil {
			if release, err = e.opts.Guard(adapter); err != nil {
				release = nil
				e.opts.Logs.Printf("[engine] the tunnel runs without its filters: %v", err)
			}
		}
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	if e.attempt != id {
		// Disconnected or replaced while starting.
		sess.close()
		_ = inst.Close()
		if release != nil {
			release()
		}
		return
	}
	// Under the lock, so a disconnect cannot run its Host.Down before this
	// Up and leave the system pointed at a tunnel that is gone.
	if e.opts.Capture && e.opts.Host != nil {
		var dns []string
		if tun, ok := built.Tun.Settings.(xray.TunSettings); ok {
			dns = tun.DNS
		}
		// A tunnel without them still carries traffic, so this is no
		// failure; the log says what is missing.
		if err := e.opts.Host.Up(dns); err != nil {
			e.opts.Logs.Printf("[engine] the system could not be set up for the tunnel: %v", err)
		}
		e.dns = dns
	}
	e.inst, e.doors, e.release = inst, built.Doors, release
	e.session = sess
	if len(built.Doors) > 1 {
		e.back = startMoveBack(built.MoveBack, e.opts.Logs)
	}
	e.setLocked(Connected, "", "")
}

// takeExtrasLocked hands over what runs beside the tunnel's instance, the
// readings and the move back, and returns what stops them, to be called
// before the instance closes. e.mu must be held.
func (e *Engine) takeExtrasLocked() func() {
	sess, back := e.session, e.back
	e.session, e.back = nil, nil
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
	return e.stop("")
}

// Close is Disconnect for the service stopping: a tunnel that was up is
// reported as killed, which the app reports as a drop.
func (e *Engine) Close() Status {
	return e.stop(ReasonKilled)
}

func (e *Engine) stop(reason string) Status {
	e.mu.Lock()
	if e.cancel != nil {
		e.cancel()
		e.cancel = nil
	}
	e.attempt++
	inst, release, extras := e.inst, e.release, e.takeExtrasLocked()
	wasUp := inst != nil
	e.inst, e.doors, e.release = nil, nil, nil
	if inst != nil {
		e.setLocked(Disconnecting, "", "")
	}
	e.mu.Unlock()

	// The filters go after the adapter, so nothing is sent around the
	// tunnel while it is still there.
	extras()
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
		reason = ""
	}
	if e.status.State != Disconnected || reason != "" {
		e.setLocked(Disconnected, reason, "")
	}
	return e.status
}

// NetworkChanged tells a door group to measure its doors again: what it knew
// about them on the previous network no longer applies. Android does the
// same when the phone moves to another network.
//
// Host.Up runs again too: on macOS a network that appears while the tunnel
// is up (an iPhone over USB, a new adapter) is a network service whose
// resolvers have not been pointed at the tunnel yet.
func (e *Engine) NetworkChanged() {
	e.mu.Lock()
	group := e.inst != nil && len(e.doors) > 1
	if e.inst != nil && e.opts.Capture && e.opts.Host != nil {
		if err := e.opts.Host.Up(e.dns); err != nil {
			e.opts.Logs.Printf("[engine] the new network could not be set up for the tunnel: %v", err)
		}
	}
	e.mu.Unlock()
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
}

// running returns the tunnel, with a nil instance when it is not up.
func (e *Engine) running() tunnel {
	e.mu.Lock()
	defer e.mu.Unlock()
	return tunnel{inst: e.inst, doors: e.doors, session: e.session, moveBack: e.back}
}

// ErrNotConnected is returned by calls that need a running tunnel.
var ErrNotConnected = errors.New("no tunnel is up")
