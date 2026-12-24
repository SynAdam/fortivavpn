// Package calls answers the app's calls to the tunnel. The desktop
// service's pipe (cmd/fortiva-core) and the iOS binding (windows/core/apple)
// take the same requests and give the same answers, so a change to a call
// reaches every platform at once.
//
// Where a call has a twin on the app's mobile channel
// (fortiva/tunnel) it has that name and answers in that shape,
// so the app passes it through.
package calls

import (
	"bytes"
	"context"
	"encoding/json"
	"runtime"
	"strings"
	"sync/atomic"
	"time"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// Options says what the calls run against.
type Options struct {
	Engine *engine.Engine
	Logs   *engine.LogSink
	// Binder names the network in tunnelStats and diagnostics. Nil leaves
	// "network" out, as on iOS, where the app reads it from the system.
	Binder engine.Binder
	// Version is the app's version the core was built for.
	Version string
	// Place answers "place". Nil leaves the call out.
	Place func() map[string]any
	// Update answers "update": install a signed update of the app (Windows,
	// cmd/fortiva-core/update_windows.go). Nil leaves the call out.
	Update func(params json.RawMessage) (any, error)
	// Ends answers "tunnelEnds" and "tunnelEndsFiled": how each tunnel
	// ended that the app has not filed yet (internal/tunnelend on the
	// desktop service). Nil leaves the calls out.
	Ends Ends
	// Keeper answers "reportAs": whom the service's own heartbeats are
	// for while the app is closed (internal/keeper on the desktop
	// service). Nil leaves the call out.
	Keeper Keeper
	// CoreCrash says the desktop service's run before this one ended on a
	// crash (engine.CrashOutput). "diagnostics" then answers core_crash until
	// the second tunnel "connect" of this run starts, so the flag covers
	// the first tunnel start after the crash, as the iOS extension's
	// record of one start does.
	CoreCrash bool
	// CoreCrashLine and CoreCrashFunc are that crash's short summary
	// (engine.CrashSummary). "diagnostics" answers each beside core_crash,
	// as core_crash_line and core_crash_func, when it is not empty. The
	// app sends them only while the backend's crash_summary switch is on
	// (ConnectDiagnostics.platformReport in lib/).
	CoreCrashLine string
	CoreCrashFunc string
	// ChecksAroundTunnel says, in "hello", that the door checks and
	// "reach" go around the tunnel while it is up, lookups included, so
	// the app can tell a tunnel that carries nothing from a network that
	// is down. Set only where that was seen to work. An app talking to a
	// service without it keeps to what it did before.
	ChecksAroundTunnel bool
	// IOS selects the iOS calls: "prepare" and "stop" in place of
	// "connect", "watch" and "disconnect", "networkChanged",
	// "selfCheck" and "selfCheckCancel", "checkLink" for the app's
	// connect, and "realPingConfig" for the app's variant tests. The
	// extension starts a tunnel in two steps, and the second step takes a
	// file descriptor, so it is a function of the binding of its own
	// (FortivaAttachTun) rather than a call.
	IOS bool
}

// Ends is where the desktop service keeps the ends of tunnels the app did
// not see (tunnelend.Store).
type Ends interface {
	// Unfiled is the ends the app has not filed, oldest first.
	Unfiled() []map[string]any
	// Filed forgets the ends of ids.
	Filed(ids []string)
}

// Keeper sends the app's heartbeats while the app is closed
// (keeper.Keeper).
type Keeper interface {
	// ReportAs takes the app's values, or forgets them when there are
	// none. An error never quotes them.
	ReportAs(params json.RawMessage) error
}

// Hello is the answer to "hello": the protocol, the versions and the
// platform.
func Hello(version string) map[string]any {
	return map[string]any{
		"protocol": control.ProtocolVersion,
		"core":     version,
		"xray":     core.Version(),
		"os":       runtime.GOOS,
		"arch":     runtime.GOARCH,
	}
}

// Handler maps the calls to the engine.
func Handler(o Options) control.Handler {
	eng, logs := o.Engine, o.Logs
	// starts counts the tunnels "connect" started, for core_crash.
	starts := new(atomic.Int64)
	return func(ctx context.Context, method string, params json.RawMessage) (any, error) {
		switch method {
		case "hello":
			h := Hello(o.Version)
			if o.ChecksAroundTunnel {
				h["checksAroundTunnel"] = true
			}
			return h, nil

		case "status":
			return eng.Status(), nil

		case "tunnelStats":
			// beat: the app's heartbeat asks, and the answer carries the
			// session block when the backend turned the readings on.
			var p struct {
				Beat bool `json:"beat"`
			}
			if err := Decode(params, &p); err != nil {
				return nil, err
			}
			return eng.Stats(p.Beat), nil

		case "realPing", "realPingDetail":
			// {link, doorOutbound?, splitter?, timeoutMs?, timed?, url?}, as
			// the app sends them to Android (engine.Check).
			var p engine.Check
			if err := Decode(params, &p); err != nil {
				return nil, err
			}
			if method == "realPing" {
				return eng.CheckDoor(ctx, p), nil
			}
			return eng.CheckDoorDetail(ctx, p), nil

		case "diagnostics":
			st := eng.Status()
			d := map[string]any{
				"core":     o.Version,
				"xray":     core.Version(),
				"state":    string(st.State),
				"core_log": strings.Join(logs.Tail(80), "\n"),
			}
			if st.Reason != "" {
				d["failure"] = st.Reason
				d["failure_error"] = st.Error
			}
			if o.CoreCrash && starts.Load() < 2 {
				d["core_crash"] = true
				if o.CoreCrashLine != "" {
					d["core_crash_line"] = o.CoreCrashLine
				}
				if o.CoreCrashFunc != "" {
					d["core_crash_func"] = o.CoreCrashFunc
				}
			}
			if o.Binder != nil {
				if network := o.Binder.Network(); network != "" {
					d["network"] = network
				}
			}
			return d, nil

		case "logs":
			var p struct {
				Lines int `json:"lines"`
			}
			if err := Decode(params, &p); err != nil {
				return nil, err
			}
			return logs.Tail(p.Lines), nil
		}

		if o.IOS {
			return iosCall(ctx, eng, method, params)
		}
		return desktopCall(ctx, o, starts, method, params)
	}
}

// desktopCall answers the calls only the desktop service has. starts
// counts the tunnels "connect" started.
func desktopCall(ctx context.Context, o Options, starts *atomic.Int64, method string, params json.RawMessage) (any, error) {
	eng := o.Engine
	switch method {
	case "watch":
		// Blocks until the status is newer than "after", so the app hears
		// of a change at once without polling. Bounded under the server's
		// call timeout; the app just asks again.
		var p struct {
			After     uint64 `json:"after"`
			TimeoutMs int    `json:"timeoutMs"`
		}
		if err := Decode(params, &p); err != nil {
			return nil, err
		}
		wait := time.Duration(p.TimeoutMs) * time.Millisecond
		if wait <= 0 || wait > 25*time.Second {
			wait = 25 * time.Second
		}
		ctx, cancel := context.WithTimeout(ctx, wait)
		defer cancel()
		return eng.Watch(ctx, p.After), nil

	case "connect":
		var req config.Request
		if err := Decode(params, &req); err != nil {
			return nil, err
		}
		// A link the engine refuses starts no tunnel, as on iOS, where
		// the app checks the link before it asks for a start.
		st, err := eng.Connect(req)
		if err == nil {
			starts.Add(1)
		}
		return st, err

	case "disconnect":
		// {reason?}: the app's word for why it stops the tunnel (TunnelStop
		// in lib/services/tunnel_channels.dart). "user", the person's own
		// stop, is kept with the end (engine.UserStop). Any other word, or
		// none, as from an older app, is a plain disconnect. A service
		// before this one never read the params, so an app may always send
		// them.
		var p struct {
			Reason string `json:"reason"`
		}
		if err := Decode(params, &p); err != nil {
			return nil, err
		}
		if p.Reason == "user" {
			return eng.UserStop(), nil
		}
		return eng.Disconnect(), nil

	case "reach":
		// The app's control fetch made by the service: {urls, timeoutMs?,
		// answer?}, answered {ok, ms, url?}, as the iOS binding takes and
		// answers it. While a tunnel is up it goes out on the physical
		// network and looks names up there (engine.Engine.Reach).
		var p engine.ReachRequest
		if err := Decode(params, &p); err != nil {
			return nil, err
		}
		out, err := eng.Reach(ctx, p)
		if err != nil {
			return nil, control.Errorf(control.CodeBadRequest, "reach: %v", err)
		}
		return out, nil

	case "place":
		if o.Place != nil {
			return o.Place(), nil
		}

	case "update":
		if o.Update != nil {
			return o.Update(params)
		}

	case "tunnelEnds":
		// The ends the app has not filed, oldest first, in the shape
		// Android's channel gives them: {id, ended_ms, ran_s, reason}.
		if o.Ends != nil {
			if err := Decode(params, &struct{}{}); err != nil {
				return nil, err
			}
			return o.Ends.Unfiled(), nil
		}

	case "reportAs":
		// {deviceId, apiBase, relays, appVersion, platform, osVersion?,
		// attempt}: whom the service's heartbeats are for while the app
		// is closed, for the tunnel up now. None, or no deviceId, forgets
		// them. Kept in memory only, never in a file or the log.
		if o.Keeper != nil {
			return nil, o.Keeper.ReportAs(params)
		}

	case "tunnelEndsFiled":
		// {ids}: the app has filed, or seen, these ends.
		if o.Ends != nil {
			var p struct {
				IDs []string `json:"ids"`
			}
			if err := Decode(params, &p); err != nil {
				return nil, err
			}
			o.Ends.Filed(p.IDs)
			return nil, nil
		}
	}
	return nil, control.Errorf(control.CodeUnknownMethod, "%s", method)
}

// iosCall answers the calls only the iOS extension has.
func iosCall(ctx context.Context, eng *engine.Engine, method string, params json.RawMessage) (any, error) {
	switch method {
	case "prepare":
		// The first half of a start: it returns once the doors answered,
		// with the state "connecting", or failed, with the state "failed"
		// and a reason. The extension then sets the interface up and
		// attaches it. A start that a stop or another prepare replaced
		// meanwhile answers NOT_CONNECTED.
		var req config.Request
		if err := Decode(params, &req); err != nil {
			return nil, err
		}
		return eng.Prepare(req)

	case "stop":
		return eng.Disconnect(), nil

	case "networkChanged":
		eng.NetworkChanged()
		return nil, nil

	case "selfCheck":
		// The tunnel's check of its own door while the app is away, which
		// the extension runs on a timer (engine.SelfCheck). online is
		// whether the phone has a network; without it, it has one. The
		// answer is words and numbers only.
		p := struct {
			Online *bool `json:"online"`
		}{}
		if err := Decode(params, &p); err != nil {
			return nil, err
		}
		online := p.Online == nil || *p.Online
		return eng.SelfCheck(ctx, online), nil

	case "selfCheckCancel":
		// The phone goes to sleep: the check under way ends at once
		// (engine.SelfCheckCancel) and answers "stopped". It takes no
		// parameters and answers {cancelled}, whether a check was under
		// way.
		if err := Decode(params, &struct{}{}); err != nil {
			return nil, err
		}
		return map[string]any{"cancelled": eng.SelfCheckCancel()}, nil

	case "realPingConfig":
		// A variant test's config: {config, url, timeoutMs, splitter?,
		// timed?}, as the app sends them to Android (engine.ConfigCheck).
		// The app checks with it, not the extension. The answer is
		// realPingDetail's, or "refused" for a check that did not run.
		var p engine.ConfigCheck
		if err := Decode(params, &p); err != nil {
			return nil, err
		}
		return eng.CheckConfig(ctx, p), nil

	case "checkLink":
		// Whether the core can read a link and make its outbound, without
		// dialling it: the app's connect refuses a link it cannot read
		// before it asks iOS for anything. The answer never quotes the
		// link.
		var p struct {
			Link string `json:"link"`
		}
		if err := Decode(params, &p); err != nil {
			return nil, err
		}
		if _, err := config.Ping(p.Link); err != nil {
			return nil, control.Errorf(control.CodeInvalidLink, "the link could not be read")
		}
		return map[string]any{"readable": true}, nil
	}
	return nil, control.Errorf(control.CodeUnknownMethod, "%s", method)
}

// Decode reads a call's parameters, refusing fields the call does not have:
// a misspelt field from the app should fail loudly, not be ignored.
func Decode(params json.RawMessage, v any) error {
	if len(params) == 0 || string(params) == "null" {
		return nil
	}
	dec := json.NewDecoder(bytes.NewReader(params))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		return control.Errorf(control.CodeBadRequest, "params: %v", err)
	}
	return nil
}
