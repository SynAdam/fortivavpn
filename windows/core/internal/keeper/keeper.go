// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Package keeper sends the app's heartbeat from the desktop service while
// the app is closed, as the Keeper does on Android
// (android/app/src/main/java/com/vpn/fortivavpn/service/Keeper.kt and
// lib/services/keeper.dart). Closing the window quits the app and leaves
// the tunnel up in the service, and without a beat the backend loses the
// session's time online and its bytes from then on.
//
// The app tells the service whom the beats are for ("reportAs"): the
// device, the backend and its relays, and the attempt behind the tunnel.
// The keeper keeps that in memory only, for the tunnel that was up when the
// app sent it, and never writes it to a file or the log. Once the app has
// not asked for the counters for [AppSilent], it reads them every [Every]
// and posts one beat to /api/v1/devices/{id}/events.
package keeper

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"sync"
	"syscall"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/agent"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

const (
	// AppSilent is how long the app must go without asking for the
	// counters before the service beats for it: Keeper.APP_SILENT_MS on
	// Android, longer than the app's own heartbeat.
	AppSilent = 7 * time.Minute
	// Every is the time from one beat to the next: the app's heartbeat
	// (VpnService.heartbeatInterval) and Keeper.TICK_MS.
	Every = 5 * time.Minute
	// kept is the most beats kept while the backend cannot be reached.
	// The oldest go first.
	kept = 6
)

// Engine is what the keeper reads of the tunnel (engine.Engine).
type Engine interface {
	Status() engine.Status
	Watch(ctx context.Context, after uint64) engine.Status
	// KeeperStats reads the counters as the app's heartbeat does, without
	// counting as the app asking.
	KeeperStats() map[string]any
	// AppAsked is when the app last asked for the counters.
	AppAsked() (time.Time, bool)
}

// Poster sends a call to the backend (agent.API).
type Poster interface {
	Post(ctx context.Context, path string, body, out any, aroundTunnel bool) error
}

// Values are whom the beats are for, as the app sends them with "reportAs".
type Values struct {
	DeviceID string `json:"deviceId"`
	// APIBase is the backend the app calls, https only.
	APIBase string `json:"apiBase"`
	// Relays are the app's relays to the backend now, in its order.
	Relays     []agent.Relay `json:"relays"`
	AppVersion string        `json:"appVersion"`
	Platform   string        `json:"platform"`
	OSVersion  string        `json:"osVersion"`
	Attempt    Attempt       `json:"attempt"`
}

// Attempt is the attempt behind the tunnel, which the app's beats name
// (VpnService._attemptFacts).
type Attempt struct {
	ID         string         `json:"attemptId"`
	Door       string         `json:"door"`
	Strategy   map[string]any `json:"strategy"`
	ServerHost string         `json:"serverHost"`
	// ConnectedMs is when the connection began and VerifiedMs when its
	// traffic was verified, in Unix milliseconds, 0 when not known.
	ConnectedMs int64 `json:"connectedMs"`
	VerifiedMs  int64 `json:"verifiedMs"`
	Moves       *int  `json:"moves"`
	Failovers   *int  `json:"failovers"`
}

// Options configure a Keeper.
type Options struct {
	Engine Engine
	// Bind keeps the calls to the backend on the physical network, as the
	// engine's own dials (engine.Binder.Control).
	Bind func(network, address string, c syscall.RawConn) error
	Logf func(format string, args ...any)

	// Tests set these: the clock, a wait on it, and the backend.
	Now   func() time.Time
	After func(d time.Duration) <-chan time.Time
	API   func(v Values) Poster
}

// Keeper sends the beats. It is safe for concurrent use.
type Keeper struct {
	o    Options
	wake chan struct{}

	mu sync.Mutex
	// values are nil while the app has given none, and seq is the status
	// of the tunnel they are for.
	values *Values
	seq    uint64
	api    Poster
	// gen moves on with every change of values, and done ends the calls
	// made for the ones before.
	gen  uint64
	done context.CancelFunc
	ctx  context.Context
	// last is when the last beat was made, zero before the first one of a
	// quiet spell of the app.
	last  time.Time
	queue []map[string]any
}

// New returns a keeper with no values.
func New(o Options) *Keeper {
	if o.Logf == nil {
		o.Logf = func(string, ...any) {}
	}
	if o.Now == nil {
		o.Now = time.Now
	}
	if o.After == nil {
		o.After = time.After
	}
	if o.API == nil {
		bind := o.Bind
		o.API = func(v Values) Poster {
			api := &agent.API{Base: v.APIBase, Version: v.AppVersion, Platform: v.Platform, Bind: bind}
			api.SetRelays(v.Relays)
			return api
		}
	}
	return &Keeper{o: o, wake: make(chan struct{}, 1)}
}

// deviceID is what a device id may hold: it goes into the call's path.
var deviceID = regexp.MustCompile(`^[A-Za-z0-9_-]{1,128}$`)

// ReportAs takes the app's values ("reportAs"). No params, or no device
// id, forgets them, as at a sign-out, an account deletion or when sharing
// goes off. Values come only for the tunnel that is up now. An error never
// quotes them, because the pipe logs a failed call.
func (k *Keeper) ReportAs(params json.RawMessage) error {
	var v Values
	if len(params) > 0 && string(params) != "null" {
		dec := json.NewDecoder(bytes.NewReader(params))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&v); err != nil {
			return control.Errorf(control.CodeBadRequest, "params could not be read")
		}
	}
	if v.DeviceID == "" {
		k.set(nil, 0)
		return nil
	}
	if !deviceID.MatchString(v.DeviceID) {
		return control.Errorf(control.CodeBadRequest, "the device id is not one the backend gives")
	}
	base, ok := httpsBase(v.APIBase)
	if !ok {
		return control.Errorf(control.CodeBadRequest, "the API base must be an https address with no path")
	}
	v.APIBase = base
	v.Relays = agent.ValidRelays(v.Relays)
	st := k.o.Engine.Status()
	if st.State != engine.Connected {
		return control.Errorf(control.CodeNotConnected, "no tunnel is up to report for")
	}
	k.set(&v, st.Seq)
	return nil
}

// httpsBase is base with no slash at its end, when it is https, names a
// host and has nothing but that.
func httpsBase(base string) (string, bool) {
	u, err := url.Parse(base)
	if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil ||
		u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") {
		return "", false
	}
	return "https://" + u.Host, true
}

// set replaces the values, nil to forget them. The beats waiting for the
// backend stay only for the same device and backend on the same tunnel.
func (k *Keeper) set(v *Values, seq uint64) {
	k.mu.Lock()
	same := v != nil && k.values != nil && seq == k.seq &&
		v.DeviceID == k.values.DeviceID && v.APIBase == k.values.APIBase
	if !same {
		k.queue = nil
		k.last = time.Time{}
	}
	if k.done != nil {
		k.done()
	}
	k.gen++
	k.values, k.seq, k.api = v, seq, nil
	k.ctx, k.done = nil, nil
	if v != nil {
		k.api = k.o.API(*v)
		k.ctx, k.done = context.WithCancel(context.Background())
	}
	k.mu.Unlock()
	k.poke()
}

func (k *Keeper) poke() {
	select {
	case k.wake <- struct{}{}:
	default:
	}
}

// Run beats until ctx ends, then forgets the values.
func (k *Keeper) Run(ctx context.Context) {
	defer k.set(nil, 0)
	// A change of the tunnel wakes the keeper, so the values of a tunnel
	// that ended are forgotten at once.
	go func() {
		var seen uint64
		for ctx.Err() == nil {
			if st := k.o.Engine.Watch(ctx, seen); st.Seq != seen {
				seen = st.Seq
				k.poke()
			}
		}
	}()
	for {
		wait := k.step(ctx)
		select {
		case <-ctx.Done():
			return
		case <-k.wake:
		case <-k.o.After(wait):
		}
	}
}

// step beats when one is due, and says how long to wait for the next look.
func (k *Keeper) step(ctx context.Context) time.Duration {
	k.mu.Lock()
	v, seq, gen, last := k.values, k.seq, k.gen, k.last
	k.mu.Unlock()
	if v == nil {
		return Every
	}
	st := k.o.Engine.Status()
	asked, up := k.o.Engine.AppAsked()
	if !up || st.State != engine.Connected || st.Seq != seq {
		// The tunnel the values were for ended or was replaced.
		k.forget(gen)
		return Every
	}
	now := k.o.Now()
	if quiet := now.Sub(asked); quiet < AppSilent {
		// The app reads the counters itself, and sends its own beats.
		k.mu.Lock()
		if k.gen == gen {
			k.last = time.Time{}
		}
		k.mu.Unlock()
		return AppSilent - quiet
	}
	if since := now.Sub(last); !last.IsZero() && !last.Before(asked) && since < Every {
		return Every - since
	}
	k.beat(ctx, v, gen, now)
	return Every
}

// forget drops the values of gen, unless newer ones came meanwhile.
func (k *Keeper) forget(gen uint64) {
	k.mu.Lock()
	current := k.gen == gen
	k.mu.Unlock()
	if current {
		k.set(nil, 0)
	}
}

// beat reads the counters, queues one beat and sends what is queued. A read
// with no counters sends nothing, as the app's beat: no reading is not zero
// bytes.
func (k *Keeper) beat(ctx context.Context, v *Values, gen uint64, now time.Time) {
	stats := k.o.Engine.KeeperStats()
	up, okUp := count(stats["bytes_up"])
	down, okDown := count(stats["bytes_down"])
	k.mu.Lock()
	if k.gen != gen {
		k.mu.Unlock()
		return
	}
	first := k.last.IsZero()
	k.last = now
	if stats != nil && okUp && okDown {
		k.queue = append(k.queue, event(v, stats, up, down, now))
		if over := len(k.queue) - kept; over > 0 {
			k.queue = k.queue[over:]
		}
	}
	queued, api, valuesCtx := k.queue, k.api, k.ctx
	k.queue = nil
	k.mu.Unlock()
	if first {
		k.o.Logf("[keeper] the app is away; the service sends its heartbeats")
	}
	if len(queued) == 0 {
		return
	}

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	defer context.AfterFunc(valuesCtx, cancel)()
	body := map[string]any{
		"events": queued,
		// Bound to the physical network, around the tunnel, as the
		// Android keeper's calls go.
		"via_tunnel": false,
		"sent_at":    stamp(k.o.Now()),
	}
	err := api.Post(ctx, "/api/v1/devices/"+v.DeviceID+"/events", body, nil, true)
	if err == nil {
		return
	}
	if refused(err) {
		k.o.Logf("[keeper] heartbeats: the backend %s, %d dropped", why(err), len(queued))
		return
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	if k.gen != gen {
		return
	}
	k.queue = append(queued, k.queue...)
	if over := len(k.queue) - kept; over > 0 {
		k.queue = k.queue[over:]
	}
	k.o.Logf("[keeper] heartbeats: the backend %s, %d kept for the next try", why(err), len(k.queue))
}

// event is one beat in the shape of the app's (VpnEventReporter._build),
// with the Android keeper's facts in diag (Keeper._beatFacts) and
// keeper set.
func event(v *Values, stats map[string]any, up, down int64, now time.Time) map[string]any {
	a := v.Attempt
	diag := map[string]any{"keeper": true}
	network, _ := stats["network"].(string)
	if network != "" {
		diag["network"] = network
	}
	if a.VerifiedMs > 0 {
		diag["verified_s"] = max(0, int64(now.Sub(time.UnixMilli(a.VerifiedMs)).Seconds()))
	}
	if a.Moves != nil {
		diag["moves"] = *a.Moves
	}
	if a.Failovers != nil {
		diag["failovers"] = *a.Failovers
	}
	if session, ok := stats["session"]; ok && session != nil {
		diag["session"] = session
	}
	e := map[string]any{
		"type":        "heartbeat",
		"app_version": v.AppVersion,
		"platform":    v.Platform,
		"bytes_up":    up,
		"bytes_down":  down,
		"diag":        diag,
		"client_ts":   stamp(now),
	}
	put := func(key, value string) {
		if value != "" {
			e[key] = value
		}
	}
	put("server_host", a.ServerHost)
	put("door", a.Door)
	put("attempt_id", a.ID)
	put("os_version", v.OSVersion)
	put("network_type", network)
	if len(a.Strategy) > 0 {
		e["strategy"] = a.Strategy
	}
	if a.ConnectedMs > 0 {
		if d := now.Sub(time.UnixMilli(a.ConnectedMs)); d >= 0 {
			e["duration_seconds"] = int64(d.Seconds())
		}
	}
	return e
}

// stamp is t as the app writes its times: UTC, to the microsecond.
func stamp(t time.Time) string {
	return t.UTC().Format("2006-01-02T15:04:05.000000Z")
}

func count(v any) (int64, bool) {
	switch n := v.(type) {
	case int64:
		return n, true
	case int:
		return int64(n), true
	case float64:
		return int64(n), true
	}
	return 0, false
}

// refused says whether the backend refused the beats as they are (422), so
// sending them again would never work. Any other failure keeps them, as the
// app and the router keep their events (VpnEventReporter, agent.flush). The
// app registers a device the backend does not know (404) and sends again;
// the service cannot, so they wait for the app.
func refused(err error) bool {
	var apiErr *agent.APIError
	return errors.As(err, &apiErr) && apiErr.Status == http.StatusUnprocessableEntity
}

// why says why a send failed without the address it went to, which holds
// the device id.
func why(err error) string {
	var apiErr *agent.APIError
	switch {
	case errors.As(err, &apiErr):
		return "answered " + strconv.Itoa(apiErr.Status)
	case errors.Is(err, context.DeadlineExceeded):
		return "timed out"
	}
	return "was not reached"
}
