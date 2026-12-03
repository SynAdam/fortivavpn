package engine

import (
	"context"
	"errors"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// ConfigCheck is one check of a variant test's config, the arguments of the
// realPingConfig call (lib/services/ping_service.dart, readConfig).
type ConfigCheck struct {
	// Config is the backend's config, the JSON text
	// `{"outbounds": [outbound, helpers...], "log": {...}}`
	// (config.PingConfig).
	Config string `json:"config"`
	// URL is what the check fetches through the outbound, as for Check.URL.
	// The backend sets it, so a check without one is not run.
	URL string `json:"url"`
	// Splitter is the app's TLS hello split, as for Check.Splitter.
	Splitter string `json:"splitter,omitempty"`
	// TimeoutMs is how long the check waits for data. The backend sets it,
	// so a check without one, or with one outside 1 to 20 seconds, is not
	// run rather than run with another wait, as on Android
	// (TestLink.timeoutMsAsSent).
	TimeoutMs *int64 `json:"timeoutMs"`
	// Timed asks for the timed check, as for Check.Timed.
	Timed bool `json:"timed,omitempty"`
}

// The words of a check that did not run. None of them quotes the config.
var (
	errConfigWait   = errors.New("the check's wait is not one it takes")
	errConfigRead   = errors.New("config could not be read")
	errConfigRefuse = errors.New("the core did not start the config")
)

// CheckConfig checks a variant test's config as CheckDoorDetail checks a
// door: the outbound alone in its own instance, two requests through it,
// the same answer. Its sockets and lookups go where a door check's go, on
// the phone's own interface while the checks are bound (BindChecks).
//
// A check that dialled nothing because it could not run answers
// "refused": true with "ms" -1 and why: no usable wait or url, a config
// that is not the shape the backend writes or that the lists refuse, or
// one the core will not start. The app reports no result for it. A server
// name that did not resolve is a failed check, with "tcp" "dns", as for a
// door named by a host.
func (e *Engine) CheckConfig(parent context.Context, c ConfigCheck) map[string]any {
	started := time.Now()
	out := map[string]any{"ms": int64(-1)}
	defer func() { out["elapsedMs"] = time.Since(started).Milliseconds() }()
	refuse := func(err error) map[string]any {
		out["refused"] = true
		out["error"] = err.Error()
		return out
	}

	if c.TimeoutMs == nil || *c.TimeoutMs < minPingTimeout.Milliseconds() || *c.TimeoutMs > maxPingTimeout.Milliseconds() {
		return refuse(errConfigWait)
	}
	wait := time.Duration(*c.TimeoutMs) * time.Millisecond
	if c.URL == "" {
		return refuse(errCheckURL)
	}
	target, err := e.checkURL(c.URL)
	if err != nil {
		return refuse(err)
	}
	ctx, cancel := context.WithDeadline(parent, started.Add(wait))
	defer cancel()

	var tl *timeline
	if c.Timed && dialerInstalled.Load() {
		tl = &timeline{}
	}
	// What a timed check says goes in once its outcome is known: after the
	// lookups for a name that did not resolve, else after the requests. A
	// refused check says none of it.
	writeTimeline := func() {
		if tl != nil {
			tl.write(out)
		}
	}
	resolve := e.lookups()
	if index, bound := checkBinding(); index > 0 && bound != nil {
		resolve = bound
	}
	door, err := config.PingConfig(ctx, c.Config, c.Splitter, tl.timedResolver(resolve))
	var lookup *config.LookupError
	switch {
	case errors.As(err, &lookup):
		writeTimeline()
		out["error"] = errNameNotFound.Error()
		out["tcp"], out["tcpMs"] = "dns", int64(0)
		return out
	case err != nil:
		return refuse(errConfigRead)
	}
	inst, err := tl.boot(door.Config)
	if err != nil {
		return refuse(errConfigRefuse)
	}
	defer writeTimeline()
	e.measure(ctx, parent, inst, door.Host, door.Port, target, wait, true, out, tl)
	return out
}
