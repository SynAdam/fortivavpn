package agent

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	mathrand "math/rand/v2"
	"net/http"
	"sync"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// Tunnel is what the agent needs of the engine.
type Tunnel interface {
	Connect(req config.Request) (engine.Status, error)
	Disconnect() engine.Status
	Status() engine.Status
	Watch(ctx context.Context, after uint64) engine.Status
	RealPing(ctx context.Context, link string) int64
	TunnelStats() map[string]any
	// DoorIndex is the position in the connect request of the door in use,
	// or false when the tunnel holds one door or none is up.
	DoorIndex() (int, bool)
}

// Options configure an Agent.
type Options struct {
	Store  *Store
	API    *API
	Tunnel Tunnel
	// Platform is what the router registers as.
	Platform string
	Version  string
	// Model and OSVersion describe the router, for the backend's device row.
	Model     string
	OSVersion string
	// Language is the router's interface language, or "en".
	Language string
	// DNS is the resolvers lookups go to through the tunnel.
	DNS []string
	// BlockAdult is the setting to block adult content
	// (config.Request.BlockAdult).
	BlockAdult bool
	// DirectCountry is the country whose sites go around the tunnel, or ""
	// (config.Request.DirectCountry).
	DirectCountry string
	// Network names the WAN's kind ("ethernet", "mobile", "wifi").
	Network func() string
	// Liveness fetches a page through the tunnel every LivenessEvery, and a
	// tunnel that fails LivenessMisses checks in a row is replaced. Only a
	// router that captures its own traffic can check this way.
	Liveness       func(ctx context.Context) error
	LivenessEvery  time.Duration
	LivenessMisses int
	// Hook is told "up" when the tunnel carries traffic and "down" when it
	// stops, so the package can send the LAN's lookups through it. It is
	// also told "down" once when Run starts, since a process that was
	// killed could not say so itself.
	Hook func(event string)
	Logf func(format string, args ...any)
	// CoreCrash says the program's run before this one ended on a crash
	// (engine.CrashOutput). The first connected event of this run then
	// says core_crash in its diag, once for the crash, as the app's
	// diagnosis says it for the first tunnel start after a crash of its
	// core. The connects after a drop do not. Failures do not either: the
	// router sends them without a diagnosis, and the backend reads any
	// diag of a failure into a verdict. The one diag a failure carries is
	// verifyDiag's, while the backend asks for it.
	CoreCrash bool

	// Timings, shortened by tests.
	Parallel      int
	Stagger       time.Duration
	PingTimeout   time.Duration
	ConnectWait   time.Duration
	RefreshEvery  time.Duration
	HeartbeatEach time.Duration
	RetryMin      time.Duration
	RetryMax      time.Duration
	ForgetFailed  time.Duration
	// NoDataWait is how long a router out of data waits before it asks the
	// backend again, unless the allowance resets sooner.
	NoDataWait time.Duration
	// BillingEvery is the least time between two asks about Premium after a
	// fetch of the doors (readBilling). A Premium code asks at once.
	BillingEvery time.Duration
	// RefusedWait is how long a program the backend refused (Refusal) waits
	// before it asks again.
	RefusedWait time.Duration
	// GiftEndWait is how long the router waits, after the event of a gift
	// it took ends, before it asks for the doors again (watchGiftEnd): a
	// random part of GiftEndSpread unless a test sets it.
	GiftEndWait func() time.Duration
}

func (o *Options) defaults() {
	if o.Platform == "" {
		o.Platform = "router"
	}
	if o.Language == "" {
		o.Language = "en"
	}
	if o.Logf == nil {
		o.Logf = func(string, ...any) {}
	}
	if o.Network == nil {
		o.Network = func() string { return "" }
	}
	if o.Hook == nil {
		o.Hook = func(string) {}
	}
	set := func(d *time.Duration, v time.Duration) {
		if *d <= 0 {
			*d = v
		}
	}
	// The app's defaults: four checks at once (door_parallel), staggered.
	if o.Parallel <= 0 {
		o.Parallel = 4
	}
	set(&o.Stagger, 300*time.Millisecond)
	set(&o.PingTimeout, 8*time.Second)
	set(&o.ConnectWait, 30*time.Second)
	set(&o.RefreshEvery, time.Hour)
	// The app's heartbeat interval (VpnService.heartbeatInterval).
	set(&o.HeartbeatEach, 5*time.Minute)
	set(&o.RetryMin, 15*time.Second)
	set(&o.RetryMax, 5*time.Minute)
	set(&o.ForgetFailed, 10*time.Minute)
	set(&o.NoDataWait, 15*time.Minute)
	// As often as the browser extension asks (BILLING_MS in browser/src/core.js).
	set(&o.BillingEvery, time.Minute)
	set(&o.RefusedWait, time.Hour)
	set(&o.LivenessEvery, time.Minute)
	if o.LivenessMisses <= 0 {
		o.LivenessMisses = 3
	}
	if o.GiftEndWait == nil {
		o.GiftEndWait = randomGiftEndWait
	}
}

// State is what the agent is doing, for the router's status page.
type State string

const (
	StateStarting  State = "starting"
	StateSearching State = "searching"
	StateConnected State = "connected"
	StatePaused    State = "paused"
	StateOffline   State = "offline"
	StateNoData    State = "out_of_data"
	// StateNoDoors is an answer with no door to dial while the allowance
	// is not used up, the reason refreshWhileUp names "no_doors". Before,
	// it was reported as out_of_data.
	StateNoDoors State = "no_doors"
	// StateRefused: the backend refused this program (Refusal), and the
	// error says why. Only a build with a preview code can get it.
	StateRefused State = "refused"
)

// Status is the agent's answer to the status page.
type Status struct {
	State    State         `json:"state"`
	Since    int64         `json:"since"`
	DeviceID string        `json:"device_id"`
	Tunnel   engine.Status `json:"tunnel"`
	Door     *Path         `json:"door,omitempty"`
	Doors    int           `json:"doors"`
	Quota    *Quota        `json:"quota,omitempty"`
	Network  string        `json:"network,omitempty"`
	Route    string        `json:"api_route,omitempty"`
	Error    string        `json:"error,omitempty"`
	Version  string        `json:"version"`
	// Location is the name of the place the tunnel's door leaves from.
	Location string `json:"location,omitempty"`
	// Locations are the places the person can choose. Picked is the server
	// of the chosen one, or 0 for automatic. PickAsking is true while the
	// backend is asked for its doors, and PickWaits once an answer, or an
	// error, came without them.
	Locations  []Location `json:"locations,omitempty"`
	Picked     int        `json:"picked,omitempty"`
	PickAsking bool       `json:"pick_asking,omitempty"`
	PickWaits  bool       `json:"pick_waits,omitempty"`
	// ConfigsAt is when the doors were last fetched from the backend.
	ConfigsAt *time.Time `json:"configs_at,omitempty"`
	// BuyOnWebsite is true when the last answer about Premium said it is on
	// sale and the backend takes keys. The page then offers the website,
	// which sells a key for "fortiva redeem", as the Windows and Mac apps do.
	// PremiumUntil is when the router's Premium ends. Both are left out until
	// an answer came, and after a call that failed.
	BuyOnWebsite bool       `json:"buy_on_website,omitempty"`
	PremiumUntil *time.Time `json:"premium_until,omitempty"`
	// YourCode is the creator's code this device uses, or left out.
	YourCode *YourCode `json:"your_code,omitempty"`
	// Gift is the event's gift of the last answer, with the backend's keys,
	// while its event lasts. Claimed is true once the router took it
	// ("fortiva gift").
	Gift *GiftEvent `json:"gift_event,omitempty"`
}

// Agent keeps the router connected.
type Agent struct {
	o Options

	mu       sync.Mutex
	status   Status
	configs  *Configs
	memory   Memory
	failed   map[DoorKey]time.Time
	wake     chan struct{}
	events   []map[string]any
	deviceID string
	// doors is the last answer that had doors. An answer to a router out of
	// data has none, and the chosen server's are kept from here (fetch).
	doors *Configs
	// held is the doors of the tunnel that is up, as the core numbers them.
	held []Path
	// picks counts the changes of the chosen location, so a connect that
	// began before one says nothing about it.
	picks int
	// asked is true from the moment the person chose a location, or went
	// back to automatic, until the tunnel connects again for it. Its doors
	// are here, so nothing waits for a call.
	asked bool
	// untold is true until the backend has heard of the choice.
	untold bool
	// asking counts the calls under way for the doors of a chosen location.
	asking int
	// crashUntold is true in a run after a crash (Options.CoreCrash) until
	// a connected event has said core_crash.
	crashUntold bool
	// failedBytes is the backend's failed_bytes switch, from the answer
	// that brings the relays (appConfig). False until one says true.
	failedBytes bool
	// refused is the backend's refusal of this program, until the wait
	// after it ends (waitRefused), or nil.
	refused *Refusal
	// giftClaimed holds the events whose gift this run took, and
	// giftRefused those the backend refused for a reason that can pass
	// (gifts off, not for this router), each with the number of door calls
	// sent by then (fetches). An answer to a later call has the backend's
	// word (hearGift). giftGone holds the events that ended (ClaimGift).
	giftClaimed, giftRefused map[int]int
	giftGone                 map[int]bool
	// giftEnd asks for the doors again after the event of a gift taken
	// ended (watchGiftEnd), or is nil.
	giftEnd *time.Timer
	// fetches counts the calls for the doors this run sent.
	fetches int

	// fetching holds one token while the doors are asked for. The calls go
	// one at a time, so an answer asked for before a choice never replaces
	// the one asked for after it.
	fetching chan struct{}
	// saving keeps the writes of the memory in order.
	saving sync.Mutex

	// billing is the last answer about Premium, or nil (readBilling).
	billing *Billing
	// codes is the last answer about the creators' codes this device used,
	// asked with every call about Premium, or nil.
	codes *codesAnswer
	// billingAt is when the last call for it began. billingQueued is true
	// from an ask until its call begins, and billingOne holds one token while
	// a call is under way. billingCalls counts the calls not ended yet, and
	// life is Run's context, which they end with.
	billingAt     time.Time
	billingQueued bool
	billingOne    chan struct{}
	billingCalls  sync.WaitGroup
	life          context.Context
}

// New returns an agent. Run starts it.
func New(o Options) *Agent {
	o.defaults()
	return &Agent{
		o:      o,
		status: Status{State: StateStarting, Since: time.Now().UnixMilli(), Version: o.Version},
		failed: map[DoorKey]time.Time{},
		wake:   make(chan struct{}, 1),

		crashUntold: o.CoreCrash,

		fetching:   make(chan struct{}, 1),
		billingOne: make(chan struct{}, 1),
	}
}

// Status returns what the agent is doing now.
func (a *Agent) Status() Status {
	a.mu.Lock()
	defer a.mu.Unlock()
	st := a.status
	st.Tunnel = a.o.Tunnel.Status()
	st.Network = a.o.Network()
	st.Route = a.o.API.Route()
	now := time.Now()
	if a.configs != nil {
		q := a.configs.Quota
		// Once the gift's event ended, the allowance no longer names it, as
		// in the app (DedicatedState.quota): the backend stops adding it
		// then, and its next answer says so.
		if g := a.configs.Gift; g != nil && !g.EndsAt.After(now) {
			q.EventGiftBytes = 0
		}
		st.Quota = &q
		if at := a.configs.FetchedAt; !at.IsZero() {
			st.ConfigsAt = &at
		}
		st.Doors = len(a.configs.Usable())
	}
	st.BuyOnWebsite = a.billing.buyOnWebsite()
	st.PremiumUntil = a.billing.until()
	st.YourCode = a.codes.yours(now)
	st.Gift = a.configs.giftAt(now, a.giftGone, a.giftRefused, a.giftClaimed)
	var inUse Location
	if st.Door = a.inUse(); st.Door != nil {
		inUse = Location{ServerID: st.Door.ServerID, Label: st.Door.Place()}
		st.Location = inUse.Label
	}
	if a.memory.Picked > 0 {
		st.Picked = a.memory.Picked
		st.PickAsking = a.asking > 0
		st.PickWaits = !st.PickAsking && a.pickWaits()
	}
	st.Locations = a.configs.Places(Location{ServerID: st.Picked, Label: a.memory.PickedPlace}, inUse)
	return st
}

// inUse is the door the tunnel goes through, or nil without one. The core
// moves to a standby door by itself, often one of another server, so it is
// not always the door the connect began with (status.Door), which the events
// name. Called with mu held.
func (a *Agent) inUse() *Path {
	if a.status.Door == nil {
		return nil
	}
	if i, ok := a.o.Tunnel.DoorIndex(); ok && i < len(a.held) {
		door := a.held[i]
		return &door
	}
	return a.status.Door
}

// pickWaits says whether the chosen location could not be loaded: the last
// answer lacks it, and what the router has of it from before does not work
// either. An answer without any door, as when the allowance is used up, says
// nothing about the location. Called with mu held.
func (a *Agent) pickWaits() bool {
	c := a.configs
	if c.withoutDoors() || a.memory.at(a.inUse()) {
		return false
	}
	return !c.Has(a.memory.Picked) || c.held && a.memory.PickMissed
}

// SetPaused turns the tunnel off (true) or back on (false). The choice
// survives a restart.
func (a *Agent) SetPaused(paused bool) {
	a.mu.Lock()
	a.memory.Paused = paused
	if paused {
		a.asked = false
	}
	a.mu.Unlock()
	a.saveMemory()
	a.poke()
}

// saveMemory writes the memory as it is now. Run and the control socket
// both change it, so the writes go one at a time and the newest one is last.
func (a *Agent) saveMemory() {
	a.saving.Lock()
	defer a.saving.Unlock()
	a.mu.Lock()
	m := a.memory
	a.mu.Unlock()
	if err := a.o.Store.SaveMemory(m); err != nil {
		a.o.Logf("[agent] save memory: %v", err)
	}
}

// SetLocation sends the router through the place the person chose: a
// server's id from Status.Locations, or 0 for automatic. When the doors are
// here the tunnel connects again at once, and the list is fetched after it.
// Otherwise the backend is asked for them first, through the tunnel while
// one is up, and the tunnel stays where it is until they are here. It
// reports false when they did not come. The choice is then kept for the next
// answer, unless the backend refused it.
func (a *Agent) SetLocation(ctx context.Context, server int) bool {
	server = max(server, 0)
	a.mu.Lock()
	was := a.memory.Picked
	if server == 0 && was == 0 {
		a.mu.Unlock()
		return true
	}
	// Asked again for one that could not be loaded.
	again := server == was && a.pickWaits()
	if server == 0 {
		// A connect under way to the place they left is noticed when it ends
		// (connect).
		door := a.inUse()
		a.asked = door != nil && door.ServerID == was
		a.forgetPick()
		if last := a.memory.LastDoor; last != nil && last.ServerID == was {
			a.memory.LastDoor = nil
		}
	} else {
		if was != server {
			a.memory.PickedPlace = a.configs.nameOf(server)
		}
		a.memory.Picked, a.memory.PickMissed = server, false
		a.picks++
		// The person asks for it now, so a door that failed a moment ago is
		// tried again.
		for k := range a.failed {
			if k.ServerID == server {
				delete(a.failed, k)
			}
		}
	}
	a.untold = true
	here := server == 0 || a.configs.Has(server) && !again
	if server > 0 {
		a.asked = here && !a.memory.Paused
	}
	if !here {
		a.asking++
	}
	place := a.memory.PickedPlace
	a.mu.Unlock()
	a.saveMemory()
	if here {
		a.poke()
		return true
	}

	if err := a.fetch(ctx, false); err != nil {
		a.o.Logf("[agent] fetch the doors of a location: %v", err)
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	a.asking--
	// The answer can move the choice to another server of the same place
	// (fetch). The person may also have chosen another one meanwhile, and
	// then that choice moves the tunnel.
	m := a.memory
	if mine := m.Picked == server || m.Picked > 0 && place != "" && m.PickedPlace == place; !mine {
		return a.configs.Has(server)
	}
	here = a.configs.Has(m.Picked)
	a.asked = here && !m.Paused
	none := a.configs != nil && a.configs.withoutDoors()
	if door := a.inUse(); door == nil || none || here && !m.at(door) {
		a.poke()
	}
	// Out of data, the location comes with the doors after the reset.
	return none || here && !(again && a.configs.held)
}

// forgetPick is called with mu held.
func (a *Agent) forgetPick() {
	a.memory.Picked, a.memory.PickedPlace, a.memory.PickMissed = 0, "", false
	a.picks++
}

// mustMove says whether the tunnel that is up has to connect again for the
// chosen location, whose doors are here, and whether it may close at once:
// when the person asks for it now and the last answer holds the doors.
// Otherwise one of them has to open first (pickOpens). When nobody asks, it
// is only for a location that waited for its doors when this tunnel began.
// The core goes back by itself to one it left (preferPick), and one that a
// connect had to go past (PickMissed) is tried again at the next connect.
func (a *Agent) mustMove() (move, atOnce bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	m := a.memory
	if m.Picked <= 0 {
		return a.asked, true
	}
	if m.PickMissed || !a.configs.Has(m.Picked) || m.at(a.inUse()) {
		a.asked = false
		return false, false
	}
	return a.asked || !m.at(a.status.Door), a.asked && !a.configs.held
}

// pickOpens checks the doors of the chosen location while the tunnel stays
// up, and says whether one opened. When none did, the location counts as
// tried, as after a connect that had to go past it.
func (a *Agent) pickOpens(ctx context.Context) bool {
	a.mu.Lock()
	picks, doors := a.picks, a.configs.doorsOf(a.memory.Picked)
	a.mu.Unlock()
	chosen := -1
	if !a.attend(ctx, func(ctx context.Context) { chosen, _ = a.search(ctx, doors) }) || ctx.Err() != nil {
		return false
	}
	a.mu.Lock()
	if chosen >= 0 {
		// Open now, so the connect tries it first.
		delete(a.failed, doors[chosen].Key())
		a.mu.Unlock()
		return true
	}
	if a.picks == picks {
		a.memory.PickMissed = true
	}
	a.mu.Unlock()
	a.saveMemory()
	a.o.Logf("[agent] no door of the chosen location opened; the tunnel stays where it is")
	return false
}

// attend runs f, and cuts it short when the person asks for something
// meanwhile (poke), so that does not wait for a call through a tunnel that
// stalled. It reports whether f ran to its end.
func (a *Agent) attend(ctx context.Context, f func(context.Context)) bool {
	if len(a.wake) > 0 {
		return false
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	done := make(chan struct{})
	go func() {
		defer close(done)
		f(ctx)
	}()
	select {
	case <-done:
		return true
	case <-a.wake:
		cancel()
		<-done
		a.poke()
		return false
	}
}

// Refresh asks the agent to fetch its doors again at once, as after a
// Premium code changed what the router may use.
func (a *Agent) Refresh() {
	a.markStale()
	a.poke()
}

// markStale makes the next round fetch the doors again, without waking the
// agent. Run uses it after a wait of its own: a poke there would end the
// next wait at once.
func (a *Agent) markStale() {
	a.mu.Lock()
	if a.configs != nil {
		a.configs.FetchedAt = time.Time{}
	}
	a.mu.Unlock()
}

func (a *Agent) poke() {
	select {
	case a.wake <- struct{}{}:
	default:
	}
}

// DeviceID is the router's id with the backend.
func (a *Agent) DeviceID() string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.deviceID
}

func (a *Agent) setState(s State, errText string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.status.State != s || a.status.Error != errText {
		a.o.Logf("[agent] %s %s", s, errText)
	}
	if a.status.State != s {
		a.status.Since = time.Now().UnixMilli()
	}
	a.status.State = s
	a.status.Error = errText
}

// Run keeps the router connected until ctx ends, then closes the tunnel.
func (a *Agent) Run(ctx context.Context) error {
	id, err := a.o.Store.DeviceID()
	if err != nil {
		return fmt.Errorf("device id: %w", err)
	}
	a.mu.Lock()
	a.deviceID = id
	a.status.DeviceID = id
	a.memory = a.o.Store.LoadMemory()
	if c, err := a.o.Store.LoadConfigs(); err == nil {
		a.configs, a.doors = c, c
		a.watchGiftEnd()
	}
	a.mu.Unlock()
	defer a.stopGiftEnd()
	if len(a.memory.Relays) > 0 {
		a.o.API.SetRelays(a.memory.Relays)
	}
	a.runContext(ctx)
	defer a.stopBilling()
	// A process that crashed or was killed while its tunnel was up left the
	// lookups pointed at the tunnel. Without a tunnel they would go nowhere.
	a.o.Hook("down")

	defer func() {
		if a.o.Tunnel.Status().State == engine.Connected {
			a.o.Hook("down")
		}
		a.o.Tunnel.Disconnect()
	}()

	registered := false
	backoff := a.o.RetryMin
	for ctx.Err() == nil {
		if a.paused() {
			if a.o.Tunnel.Status().State != engine.Disconnected {
				a.o.Hook("down")
				a.o.Tunnel.Disconnect()
				a.event("disconnected", nil)
				a.flush(ctx)
			}
			a.setState(StatePaused, "")
			a.sleep(ctx, time.Hour)
			continue
		}
		if r := a.refusal(); r != nil {
			a.waitRefused(ctx, *r)
			registered = false
			continue
		}
		// Someone who just chose a location whose doors are here waits for
		// no call: the list is fetched once the new tunnel is up (stay).
		now := a.chosenNow()
		if !registered && !now {
			registered = a.register(ctx) == nil
			if a.refusal() != nil {
				continue
			}
			a.appConfig(ctx)
			if registered {
				a.readBilling(false)
			}
		}

		// Doors from the backend, asked around the tunnel so it orders them
		// for the router's own network; the saved ones when it cannot be
		// reached.
		if !now && a.configsStale(a.o.RefreshEvery) {
			if err := a.fetch(ctx, true); err != nil {
				a.o.Logf("[agent] fetch doors: %v", err)
			}
		}
		if a.refusal() != nil {
			continue
		}
		cfg := a.currentConfigs()
		if cfg == nil {
			a.setState(StateOffline, "the backend could not be reached and no doors are saved")
			a.sleep(ctx, backoff)
			backoff = min(backoff*2, a.o.RetryMax)
			continue
		}
		if cfg.Quota.OutOfData() || len(cfg.Usable()) == 0 {
			// The same wait either way; only what the status says differs.
			if cfg.Quota.OutOfData() {
				a.setState(StateNoData, "")
			} else {
				a.setState(StateNoDoors, "the backend sent no doors")
			}
			wait := a.o.NoDataWait
			if r := cfg.Quota.ResetsAt; r != nil && time.Until(*r) > 0 && time.Until(*r) < wait {
				wait = time.Until(*r) + time.Second + randomRefillWait()
			}
			a.sleep(ctx, wait)
			a.markStale()
			continue
		}

		if a.connect(ctx, cfg) {
			backoff = a.o.RetryMin
			a.stay(ctx)
			continue
		}
		// No door carried a tunnel. Ask the backend again before the next
		// round: the doors may have changed, and the network surely has.
		a.setState(StateOffline, "no door carried a tunnel")
		a.flush(ctx)
		a.sleep(ctx, backoff)
		backoff = min(backoff*2, a.o.RetryMax)
		a.markStale()
	}
	return nil
}

// RefillSpread is the longest wait, after a spent allowance resets, before
// the doors are asked for again. The reset is the same moment for everyone,
// so each router waits a random part of it, as the app does
// (DedicatedState.refillSpread).
const RefillSpread = 30 * time.Second

func randomRefillWait() time.Duration {
	return time.Duration(mathrand.Int64N(int64(RefillSpread) + 1))
}

func (a *Agent) paused() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.memory.Paused
}

// chosenNow says whether the person just chose a location that the router can
// connect through without asking the backend.
func (a *Agent) chosenNow() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.asked && !a.configs.withoutDoors()
}

func (a *Agent) currentConfigs() *Configs {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.configs
}

func (a *Agent) configsStale(age time.Duration) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.configs == nil || time.Since(a.configs.FetchedAt) > age
}

// sleep waits for d, a poke or the end of ctx.
func (a *Agent) sleep(ctx context.Context, d time.Duration) {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-t.C:
	case <-a.wake:
	case <-ctx.Done():
	}
}

func (a *Agent) register(ctx context.Context) error {
	body := map[string]any{
		"device_id":    a.DeviceID(),
		"platform":     a.o.Platform,
		"app_version":  a.o.Version,
		"device_model": a.o.Model,
		"os_version":   a.o.OSVersion,
		"language":     a.o.Language,
	}
	err := a.o.API.Post(ctx, "/api/v1/devices/register", body, nil, false)
	if err != nil {
		a.o.Logf("[agent] register: %v", err)
		a.noteRefusal(err)
	}
	return err
}

// appConfig reads the backend's relays, which replace the built-in ones,
// and its failed_bytes switch. The call names the router, so the backend
// places it by its own country rather than by the network it calls from, as
// the app's call does.
func (a *Agent) appConfig(ctx context.Context) {
	var out struct {
		Relays []Relay `json:"api_relays"`
		// Read apart (failedBytesOn), so a block that cannot be read never
		// costs the relays.
		ConnectionData json.RawMessage `json:"connection_data"`
	}
	if err := a.o.API.GetAs(ctx, "/api/v1/app/config", a.DeviceID(), &out, false); err != nil {
		return
	}
	a.mu.Lock()
	a.failedBytes = failedBytesOn(out.ConnectionData)
	a.mu.Unlock()
	if relays := ValidRelays(out.Relays); len(relays) > 0 {
		a.o.API.SetRelays(relays)
		a.mu.Lock()
		a.memory.Relays = relays
		a.mu.Unlock()
		a.saveMemory()
	}
}

// failedBytesOn is failed_bytes of the backend's connection_data block. A
// missing block or key, and any value but true, is off, as in the app
// (ConnectionData.failedBytes).
func failedBytesOn(block json.RawMessage) bool {
	var data map[string]any
	if json.Unmarshal(block, &data) != nil {
		return false
	}
	on, _ := data["failed_bytes"].(bool)
	return on
}

// verifyDiag is what a verify_failed event says about the doors that did
// not answer, in the app's keys (VpnService): the bytes that came back
// through them (verify_bytes), and the key of the door in use
// (verify_door). doors is the doors of the request. It is nil while the
// backend's switch is off, and leaves out what the core could not say.
func (a *Agent) verifyDiag(end *engine.VerifyEnd, doors []Path) map[string]any {
	a.mu.Lock()
	on := a.failedBytes
	a.mu.Unlock()
	if !on || end == nil {
		return nil
	}
	diag := map[string]any{}
	if end.Down >= 0 {
		diag["verify_bytes"] = end.Down
	}
	if end.Door >= 0 && end.Door < len(doors) && doors[end.Door].Door != "" {
		diag["verify_door"] = doors[end.Door].Door
	}
	return diag
}

// fetch asks the backend for the router's doors. aroundTunnel sends the
// request on the WAN, so the backend orders the doors for that network.
func (a *Agent) fetch(ctx context.Context, aroundTunnel bool) error {
	select {
	case a.fetching <- struct{}{}:
		defer func() { <-a.fetching }()
	case <-ctx.Done():
		return ctx.Err()
	}
	a.mu.Lock()
	picked := a.memory.Picked
	// Counted before the call leaves, so no call sent after a claim is
	// ever taken for one sent before it (hearGift).
	a.fetches++
	sent := a.fetches
	a.mu.Unlock()
	var c Configs
	body := map[string]any{
		"device_id":  a.DeviceID(),
		"via_tunnel": !aroundTunnel && a.o.Tunnel.Status().State == engine.Connected,
		// This build reads spare, locations and pick.
		"offers": true,
		// It shows an event's gift card (gift_event), in English: the LuCI
		// page is English only. It also shows the card that gives Premium
		// days to a router with Premium.
		"event_gifts":         true,
		"event_gifts_premium": true,
		"lang":                "en",
	}
	if picked > 0 {
		body["picked_server_id"] = picked
	}
	err := a.o.API.Post(ctx, "/api/v1/configs/dedicated", body, &c, aroundTunnel)
	if answered(err, http.StatusNotFound) && a.register(ctx) == nil {
		// An unknown device: the register before this call was lost, or the
		// backend lost the device. Known again, it asks once more, as the
		// app does (DedicatedState). Without this a new router waited
		// RetryMin for its first doors.
		err = a.o.API.Post(ctx, "/api/v1/configs/dedicated", body, &c, aroundTunnel)
	}
	if err != nil {
		a.noteRefusal(err)
		return err
	}
	c.FetchedAt = time.Now().UTC()
	word := c.Pick
	c.Pick = ""
	a.mu.Lock()
	// The person may have chosen another one while the call was under way.
	// Then this answer says nothing about the choice, whose doors stay.
	ours := a.memory.Picked == picked
	refused := 0
	if now := a.memory.Picked; now > 0 && !c.Has(now) {
		other := c.inPlace(a.memory.PickedPlace)
		switch {
		case !ours, word == pickLater && a.doors.Has(now):
			c.keep(a.doors, now)
		case other > 0:
			// The server is gone, and its place has another one: the choice
			// is the place, so it moves there.
			a.memory.Picked, a.memory.PickMissed = other, false
			a.picks++
		case word == pickRefused:
			refused = now
			a.forgetPick()
		default:
			c.keep(a.doors, now)
		}
	}
	if name := c.nameOf(a.memory.Picked); name != "" {
		a.memory.PickedPlace = name
	}
	if ours {
		// The first answer after the choice can bring other doors than the
		// saved ones the connect just tried.
		if a.untold && !sameDoors(c.doorsOf(picked), a.doors.doorsOf(picked)) {
			a.memory.PickMissed = false
		}
		a.untold = false
	}
	if !c.withoutDoors() {
		a.doors = &c
	} else if len(c.Locations) == 0 {
		// The list keeps the places, by name, until there is data again.
		for _, at := range a.configs.Places(Location{}, Location{}) {
			if at.ServerID != refused {
				c.Locations = append(c.Locations, at)
			}
		}
	}
	a.configs = &c
	a.refused = nil
	a.hearGift(c.Gift, sent)
	a.watchGiftEnd()
	a.mu.Unlock()
	a.saveMemory()
	if err := a.o.Store.SaveConfigs(&c); err != nil {
		a.o.Logf("[agent] save doors: %v", err)
	}
	a.readBilling(false)
	return nil
}

// connect finds an open door and starts a tunnel through it. It reports
// whether a tunnel came up.
func (a *Agent) connect(ctx context.Context, cfg *Configs) bool {
	a.setState(StateSearching, "")
	a.mu.Lock()
	if cfg == a.configs {
		// With a newer answer the choice may need its doors (stay).
		a.asked = false
	}
	picks, m := a.picks, a.memory
	now, paths := time.Now(), cfg.Usable()
	order := m
	if leavesBusy(paths, m, a.failed, now, a.o.ForgetFailed) {
		// The door that last worked keeps its place in the backend's order.
		order.LastDoor = nil
		a.memory.BusyLeft = now
		a.o.Logf("[agent] the server of the door that last worked is marked busy; the search starts where the backend's order starts")
	}
	ordered := Order(paths, order, a.failed, now, a.o.ForgetFailed)
	a.mu.Unlock()
	attempt := newAttemptID()

	chosen, results := a.search(ctx, ordered)
	if chosen < 0 {
		a.event("connect_failed", map[string]any{"error": "no door open", "attempt_id": attempt})
		return false
	}

	// The chosen door, then the next open ones if it fails to carry.
	for chosen >= 0 && ctx.Err() == nil && !a.paused() {
		p := ordered[chosen]
		doors := Held(ordered, chosen, results)
		req := Request(doors, a.o.DNS)
		if m.Picked > 0 {
			preferPick(&req, doors, m)
		}
		req.BlockAdult = a.o.BlockAdult
		req.DirectCountry = a.o.DirectCountry
		a.o.Logf("[agent] connecting through %s on server %d with %d standby doors", p.Door, p.ServerID, len(req.Alternates))
		st, err := a.o.Tunnel.Connect(req)
		if err == nil {
			st = a.await(ctx, st.Seq)
		}
		if err == nil && st.State == engine.Connected {
			a.mu.Lock()
			k := p.Key()
			a.memory.LastDoor = &k
			switch {
			case a.picks == picks && cfg.Has(m.Picked):
				a.memory.PickMissed = p.ServerID != m.Picked
			case m.Picked > 0 && a.memory.Picked == 0 && p.ServerID == m.Picked:
				// The person went back to automatic meanwhile. SetLocation
				// woke the agent, and the tunnel moves once it is up (stay).
				a.asked, a.memory.LastDoor = true, nil
			}
			delete(a.failed, k)
			door := p
			a.status.Door = &door
			a.held = doors
			crashed := a.crashUntold
			a.crashUntold = false
			a.mu.Unlock()
			a.saveMemory()
			a.setState(StateConnected, "")
			a.o.Hook("up")
			connected := map[string]any{"door": p.Door, "server_host": p.Host(), "attempt_id": attempt}
			if crashed {
				connected["diag"] = map[string]any{"core_crash": true}
			}
			a.event("connected", connected)
			a.attend(ctx, a.flush)
			return true
		}
		reason := "connect_failed"
		text := ""
		if err != nil {
			text = err.Error()
		} else {
			text = st.Error
			if st.Reason == engine.ReasonVerify {
				reason = "verify_failed"
			}
		}
		a.noteFailed(p.Key())
		failed := map[string]any{"door": p.Door, "server_host": p.Host(), "error": text, "attempt_id": attempt}
		if reason == "verify_failed" {
			if diag := a.verifyDiag(st.VerifyEnd, doors); len(diag) > 0 {
				failed["diag"] = diag
			}
		}
		a.event(reason, failed)
		chosen = nextOpen(results, chosen)
	}
	return false
}

// search checks the doors (Search) and notes the ones it found closed.
func (a *Agent) search(ctx context.Context, doors []Path) (int, []int64) {
	ping := func(ctx context.Context, link string) int64 {
		ctx, cancel := context.WithTimeout(ctx, a.o.PingTimeout)
		defer cancel()
		return a.o.Tunnel.RealPing(ctx, link)
	}
	chosen, results := Search(ctx, doors, ping, a.o.Parallel, a.o.Stagger)
	for i, ms := range results {
		if ms == -1 {
			a.noteFailed(doors[i].Key())
		}
	}
	return chosen, results
}

// nextOpen is the next door after i that a check found open.
func nextOpen(results []int64, i int) int {
	for j := i + 1; j < len(results); j++ {
		if results[j] >= 0 {
			return j
		}
	}
	return -1
}

// await waits until the tunnel has left "connecting".
func (a *Agent) await(ctx context.Context, after uint64) engine.Status {
	ctx, cancel := context.WithTimeout(ctx, a.o.ConnectWait)
	defer cancel()
	for {
		st := a.o.Tunnel.Watch(ctx, after)
		if st.State != engine.Connecting || ctx.Err() != nil {
			return st
		}
		after = st.Seq
	}
}

// stay keeps the tunnel up: it beats every HeartbeatEach, fetches the doors
// every RefreshEvery, checks the tunnel carries traffic, and returns when the
// tunnel went down, the person paused it or chose another location, or the
// allowance ran out.
func (a *Agent) stay(ctx context.Context) {
	up := time.Now()
	beat := time.NewTicker(a.o.HeartbeatEach)
	defer beat.Stop()
	live := time.NewTicker(a.o.LivenessEvery)
	defer live.Stop()
	refresh := time.NewTicker(a.o.RefreshEvery)
	defer refresh.Stop()
	misses := 0

	watchCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	changed := make(chan engine.Status, 1)
	go func() {
		seq := a.o.Tunnel.Status().Seq
		for watchCtx.Err() == nil {
			st := a.o.Tunnel.Watch(watchCtx, seq)
			if st.Seq > seq {
				seq = st.Seq
				if st.State != engine.Connected {
					select {
					case changed <- st:
					default:
					}
					return
				}
			}
		}
	}()

	// closeUp closes the session. The lookups go back to the WAN first. The
	// last beat goes next, while the core still holds the bytes since the
	// one before. Then the event, which still names the door, and the door
	// is cleared so later events do not carry it.
	closeUp := func(kind string, extra map[string]any, disconnect, failed bool) {
		a.o.Hook("down")
		a.heartbeat(up)
		if disconnect {
			a.o.Tunnel.Disconnect()
		}
		if extra == nil {
			extra = map[string]any{}
		}
		extra["duration_seconds"] = int(time.Since(up).Seconds())
		a.event(kind, extra)
		a.mu.Lock()
		if failed && a.status.Door != nil {
			a.failed[a.status.Door.Key()] = time.Now()
		}
		a.status.Door = nil
		a.mu.Unlock()
	}
	end := func(kind string, extra map[string]any, disconnect, failed bool) {
		closeUp(kind, extra, disconnect, failed)
		a.flush(ctx)
	}
	// move ends the session when the chosen location is another one, and
	// reports whether it did. When nobody asks for it now, as when an answer
	// brought the doors of a location chosen before, one of them has to open
	// first. The next connect starts at once, so the events are sent after
	// it, not while the network has no tunnel.
	move := func() bool {
		must, atOnce := a.mustMove()
		if !must || !atOnce && !a.pickOpens(ctx) {
			return false
		}
		closeUp("disconnected", nil, true, false)
		return true
	}
	// noData ends the session when a fetch says the allowance is spent or
	// no door is left, and reports whether it did.
	noData := func() bool {
		var reason string
		if !a.attend(ctx, func(ctx context.Context) { reason = a.refreshWhileUp(ctx) }) || reason == "" {
			return false
		}
		end("disconnected", map[string]any{"diag": map[string]any{"reason": reason}}, true, false)
		return true
	}

	if a.backendUntold() {
		a.poke()
	}
	for {
		select {
		case <-ctx.Done():
			// The service is stopping. procd kills the process if it takes
			// too long, so the lookups go back to the WAN before anything
			// that waits on the backend.
			a.o.Hook("down")
			a.heartbeat(up)
			a.event("disconnected", map[string]any{"duration_seconds": int(time.Since(up).Seconds())})
			flushCtx, done := context.WithTimeout(context.Background(), 5*time.Second)
			a.flush(flushCtx)
			done()
			return
		case st := <-changed:
			end("dropped", map[string]any{"error": st.Reason + " " + st.Error}, false, true)
			return
		case <-a.wake:
			if a.paused() {
				end("disconnected", nil, true, false)
				return
			}
			// A location chosen now goes first: its doors are here, and a
			// call through a tunnel that stalled takes many seconds.
			if move() || noData() || move() {
				return
			}
			// The events a wake kept from being sent (attend).
			a.attend(ctx, a.flush)
		case <-beat.C:
			a.heartbeat(up)
			a.attend(ctx, a.flush)
		case <-refresh.C:
			// The answer can bring the doors of a location chosen before.
			if noData() || move() {
				return
			}
		case <-live.C:
			if a.o.Liveness == nil {
				continue
			}
			var err error
			checked := a.attend(ctx, func(ctx context.Context) {
				ctx, done := context.WithTimeout(ctx, 15*time.Second)
				defer done()
				err = a.o.Liveness(ctx)
			})
			if !checked {
				continue
			}
			if err == nil {
				misses = 0
				continue
			}
			misses++
			a.o.Logf("[agent] the tunnel did not carry a check (%d of %d): %v", misses, a.o.LivenessMisses, err)
			if misses >= a.o.LivenessMisses {
				end("dropped", map[string]any{"error": "stalled"}, true, true)
				return
			}
		}
	}
}

// refreshWhileUp fetches the doors through the tunnel and says why the
// tunnel must close: "out_of_data" when the allowance ran out, "no_doors"
// when the backend sent none, "refused" when it refused the program
// (Refusal). It returns "" to keep the tunnel.
func (a *Agent) refreshWhileUp(ctx context.Context) string {
	if err := a.fetch(ctx, false); err != nil {
		a.o.Logf("[agent] refresh doors: %v", err)
		if a.refusal() != nil {
			return "refused"
		}
		return ""
	}
	cfg := a.currentConfigs()
	switch {
	case cfg == nil:
		return ""
	case cfg.Quota.OutOfData():
		return "out_of_data"
	case len(cfg.Usable()) == 0:
		return "no_doors"
	}
	return ""
}

func (a *Agent) backendUntold() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.untold
}

func (a *Agent) noteFailed(k DoorKey) {
	a.mu.Lock()
	a.failed[k] = time.Now()
	a.mu.Unlock()
}

// heartbeat queues a beat with the bytes the doors carried since the last
// one, from the core's own counters, as the app's beat carries them.
func (a *Agent) heartbeat(up time.Time) {
	stats := a.o.Tunnel.TunnelStats()
	if stats == nil {
		return
	}
	extra := map[string]any{"duration_seconds": int(time.Since(up).Seconds())}
	if v, ok := stats["bytes_up"].(int64); ok {
		extra["bytes_up"] = v
	}
	if v, ok := stats["bytes_down"].(int64); ok {
		extra["bytes_down"] = v
	}
	diag := map[string]any{}
	if v, ok := stats["door_index"]; ok {
		diag["door_index"] = v
	}
	if len(diag) > 0 {
		extra["diag"] = diag
	}
	a.event("heartbeat", extra)
}

// event queues one row for /devices/{id}/events.
func (a *Agent) event(kind string, extra map[string]any) {
	e := map[string]any{
		"type":        kind,
		"app_version": a.o.Version,
		"platform":    a.o.Platform,
		"os_version":  a.o.OSVersion,
		"client_ts":   time.Now().UTC().Format(time.RFC3339),
	}
	if n := a.o.Network(); n != "" {
		e["network_type"] = n
	}
	a.mu.Lock()
	if door := a.status.Door; door != nil {
		e["door"] = door.Door
		e["server_host"] = door.Host()
	}
	a.mu.Unlock()
	for k, v := range extra {
		e[k] = v
	}
	a.mu.Lock()
	a.events = append(a.events, e)
	a.trimEvents()
	a.mu.Unlock()
}

// eventsKept is the most events the router keeps for the backend.
const eventsKept = 200

// eventsPerBatch is the most events one call carries: the backend refuses
// more (413), as VpnEventReporter.batchSize says.
const eventsPerBatch = 50

// trimEvents drops the oldest events past eventsKept: a router that cannot
// reach the backend for days keeps the newest. Called with mu held.
func (a *Agent) trimEvents() {
	if over := len(a.events) - eventsKept; over > 0 {
		a.events = a.events[over:]
	}
}

// flushCalls is the most events calls one flush makes. The router flushes in
// the loop that watches the tunnel, and that loop waits for it. 200 events
// take 4 calls, so only a flush that goes one event at a time after a 422
// gets here.
const flushCalls = 8

// flush sends the queued events, eventsPerBatch at a time, oldest first, as
// VpnEventReporter._flushEvents does. A failed call keeps every event not
// sent for the next try, whatever the answer, with two exceptions. A 404
// registers the router and sends the same batch once more, once a flush. A
// 422 refuses something in the batch, and the same batch would be refused
// again, so the rest of this flush goes one event at a time and only the
// events refused on their own are dropped. After flushCalls calls, the
// events not sent wait for the next flush.
func (a *Agent) flush(ctx context.Context) {
	a.mu.Lock()
	queued := a.events
	a.events = nil
	a.mu.Unlock()
	size := eventsPerBatch
	registerTried := false
	dropped := 0
	for calls := 0; len(queued) > 0 && calls < flushCalls; calls++ {
		batch := queued[:min(len(queued), size)]
		viaTunnel := a.o.Tunnel.Status().State == engine.Connected
		body := map[string]any{
			"events":     batch,
			"via_tunnel": viaTunnel,
			"sent_at":    time.Now().UTC().Format(time.RFC3339),
		}
		err := a.o.API.Post(ctx, "/api/v1/devices/"+a.DeviceID()+"/events", body, nil, false)
		if answered(err, http.StatusNotFound) && !registerTried {
			// The backend does not know the router: register it and send
			// the same batch again.
			registerTried = true
			if a.register(ctx) == nil {
				continue
			}
		}
		if err != nil && !answered(err, http.StatusUnprocessableEntity) {
			break
		}
		if err != nil && len(batch) > 1 {
			// Find the events it refuses: the rest of this flush goes one by
			// one.
			size = 1
			continue
		}
		if err != nil {
			dropped++
		}
		queued = queued[len(batch):]
	}
	if len(queued) > 0 {
		// The ones not sent go first next time, before those recorded
		// meanwhile.
		a.mu.Lock()
		a.events = append(queued, a.events...)
		a.trimEvents()
		a.mu.Unlock()
	}
	if dropped > 0 {
		a.o.Logf("[agent] events: the backend answered %d, %d dropped", http.StatusUnprocessableEntity, dropped)
	}
}

// answered says whether err is the backend's answer with this status, come
// direct or through a relay.
func answered(err error, status int) bool {
	var apiErr *APIError
	return errors.As(err, &apiErr) && apiErr.Status == status
}

// Redeem applies a Premium code to the router, then fetches its doors
// again, since Premium changes them, and asks about Premium again for the
// day it ends.
func (a *Agent) Redeem(ctx context.Context, code string) (map[string]any, error) {
	var out map[string]any
	err := a.o.API.Post(ctx, "/api/v1/devices/"+a.DeviceID()+"/billing/redeem", map[string]any{"code": code}, &out, false)
	if err != nil {
		return nil, err
	}
	a.Refresh()
	a.readBilling(true)
	return out, nil
}

func newAttemptID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return hex.EncodeToString(b[:])
}
