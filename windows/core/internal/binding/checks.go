package binding

import (
	"context"
	"encoding/json"
	"math"
	"net"
	"net/netip"
	"runtime/debug"
	"runtime/metrics"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// bindChecks binds the app's door checks to the phone's own interface
// while Fortiva's tunnel is up, or stops binding them
// (engine.BindChecks): {"interface": n}, the interface's index from the
// system's path (NWInterface.index), or 0. The app calls it; the
// extension never needs it.
//
// The result is {"bound": bool, "aroundTunnel": bool}. aroundTunnel says
// that a socket bound to the interface takes the interface's own way out
// rather than the tunnel's (engine.BoundLeavesOn). The app counts its
// checks as reading the phone's network only then: a check that still
// went through the tunnel would call every door open.
func bindChecks(params json.RawMessage) (any, error) {
	var p struct {
		Interface *int `json:"interface"`
	}
	if err := calls.Decode(params, &p); err != nil {
		return nil, err
	}
	if p.Interface == nil {
		return nil, control.Errorf(control.CodeBadRequest, "bindChecks needs interface")
	}
	index := *p.Interface
	var resolve config.Resolver
	if index > 0 {
		resolve = checkResolver(index)
	}
	if err := engine.BindChecks(index, resolve); err != nil {
		return nil, control.Errorf(control.CodeBadRequest, "bindChecks: %v", err)
	}
	bound := index > 0
	return map[string]any{
		"bound":        bound,
		"aroundTunnel": bound && engine.BoundLeavesOn(index),
	}, nil
}

// reach is the app's control fetch made in the core (engine.Reach):
// {"urls": [...], "timeoutMs"?: n, "answer"?: "ok" | "204" | "any"},
// answered with {"ok": bool, "ms": n, "url"?: the address that answered}.
// While bindChecks has bound the checks, the fetch goes out on the
// phone's own interface and looks names up there, as the checks do. The
// app calls it while our tunnel is up (ios/Runner/TunnelChannel.swift).
func reach(params json.RawMessage) (any, error) {
	var p engine.ReachRequest
	if err := calls.Decode(params, &p); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	out, err := engine.Reach(ctx, p)
	if err != nil {
		return nil, control.Errorf(control.CodeBadRequest, "reach: %v", err)
	}
	return out, nil
}

// scopedLookupTimeout bounds the lookup on the interface's own resolvers,
// which leaves the rest of a door check's 3 seconds for the system's
// resolvers when the interface's do not answer.
const scopedLookupTimeout = 2 * time.Second

// checkResolver looks a door's name up for a check bound to the interface
// with this index: on that interface's own DNS servers first
// (lookupOnInterface), then on the system's. The system's go through the
// tunnel: a live tunnel answers them, and the address is still dialled
// around it; a dead one does not, and the check fails at the lookup.
// On a network without IPv4 only the IPv6 answers are kept, as for the
// tunnel's own doors (resolve).
func checkResolver(index int) config.Resolver {
	return func(ctx context.Context, host string) ([]netip.Addr, error) {
		scoped, cancel := context.WithTimeout(ctx, scopedLookupTimeout)
		addrs, err := lookupOnInterface(scoped, host, index)
		cancel()
		if err != nil || len(addrs) == 0 {
			addrs, err = net.DefaultResolver.LookupNetIP(ctx, "ip", host)
			if err != nil {
				return nil, err
			}
		}
		state.Lock()
		ipv4 := state.ipv4
		state.Unlock()
		return PreferFamily(addrs, ipv4), nil
	}
}

// memoryMetrics are the Go runtime's readings Memory reports. Reading them
// does not stop the program, unlike runtime.ReadMemStats.
var memoryMetrics = []string{
	"/memory/classes/heap/objects:bytes",
	"/memory/classes/heap/unused:bytes",
	"/memory/classes/heap/stacks:bytes",
	"/memory/classes/total:bytes",
	"/memory/classes/heap/released:bytes",
	"/sched/goroutines:goroutines",
}

// Memory is what the Go runtime holds in this process, for the
// extension's memory reading (design section 2.19): "heap_mib", the heap
// in use (runtime.MemStats.HeapInuse), "stacks_mib", the goroutines'
// stacks (StackInuse), "go_mib", everything the runtime has mapped and not
// given back to the system, and "goroutines". MiB to one decimal. These
// are the numbers engine/footprint_darwin_test.go reads on a Mac. While a
// tunnel is up on the iOS core it adds the TUN inbound's counts
// (tcpCounts).
func Memory() map[string]any {
	samples := make([]metrics.Sample, len(memoryMetrics))
	for i, name := range memoryMetrics {
		samples[i].Name = name
	}
	metrics.Read(samples)
	value := func(i int) uint64 {
		if samples[i].Value.Kind() != metrics.KindUint64 {
			return 0
		}
		return samples[i].Value.Uint64()
	}
	objects, unused, stacks := value(0), value(1), value(2)
	total, released := value(3), value(4)
	mapped := uint64(0)
	if total > released {
		mapped = total - released
	}
	out := map[string]any{
		"heap_mib":   mib(objects + unused),
		"stacks_mib": mib(stacks),
		"go_mib":     mib(mapped),
		"goroutines": value(5),
	}
	state.Lock()
	eng := state.eng
	state.Unlock()
	if eng != nil {
		if c, ok := eng.TCPCounts(); ok {
			tcpCounts(out, c)
		}
	}
	return out
}

// tcpCounts adds the TUN inbound's counts of the iOS core to a memory
// reading (engine.Engine.TCPCounts, issue #524): "tcp_open", the TCP
// connections open through the tunnel now, "syn_refused", the SYNs it
// dropped at its limit of 224 at once (retries included), and "limit_closed", the idle ones
// it ended by itself near that limit, both since the tunnel started.
func tcpCounts(out map[string]any, c engine.TCPCounts) {
	out["tcp_open"] = c.Open
	out["syn_refused"] = c.Refused
	out["limit_closed"] = c.LimitClosed
}

// The defaults of trimMemory: the connections that carried nothing for 10
// seconds, and at most 56 a call, a quarter of the 224 the iOS core's TUN
// inbound takes at once (ios/core/patches/xray-tun-tcp-memory.patch).
const (
	trimIdleSeconds = 10
	trimMost        = 56
)

// trimMemory is what the extension asks for when its footprint nears
// iOS's limit of 50 MiB (MemoryTrim in ios/Shared/TunnelRecord.swift,
// issue #524): {"idleSeconds"?: n, "most"?: n}. It ends at most `most` of
// the TCP connections open through the tunnel that have carried nothing
// for idleSeconds or longer, the idlest first (engine.Engine.CloseIdle),
// then gives the memory the Go runtime holds and does not use back to the
// system (debug.FreeOSMemory). The answer is {"closed": n, "open": n}, the
// connections it ended and those open before.
//
// Only the iOS extension calls it. Windows and macOS run the desktop
// service, which does not link this package and has no such call
// (internal/calls), so nothing changes there; and nothing here runs until
// the extension calls it.
func trimMemory(params json.RawMessage) (any, error) {
	idle, most, err := trimParams(params)
	if err != nil {
		return nil, err
	}
	state.Lock()
	eng := state.eng
	state.Unlock()
	if eng == nil {
		return nil, control.Errorf(control.CodeBadRequest, "call FortivaInit first")
	}
	closed, open := eng.CloseIdle(idle, most)
	debug.FreeOSMemory()
	return map[string]any{"closed": closed, "open": open}, nil
}

// trimParams reads trimMemory's parameters: how long a connection must
// have carried nothing to be ended, from idleSeconds, and how many to end
// at most. A parameter not given takes its default (trimIdleSeconds,
// trimMost).
func trimParams(params json.RawMessage) (idle time.Duration, most int, err error) {
	var p struct {
		IdleSeconds *int `json:"idleSeconds"`
		Most        *int `json:"most"`
	}
	if err := calls.Decode(params, &p); err != nil {
		return 0, 0, err
	}
	seconds, most := trimIdleSeconds, trimMost
	if p.IdleSeconds != nil {
		seconds = *p.IdleSeconds
	}
	if p.Most != nil {
		most = *p.Most
	}
	if seconds < 0 || most < 0 {
		return 0, 0, control.Errorf(control.CodeBadRequest, "trimMemory: idleSeconds and most cannot be negative")
	}
	return time.Duration(seconds) * time.Second, most, nil
}

// mib is bytes in MiB, to one decimal.
func mib(bytes uint64) float64 {
	return math.Round(float64(bytes)/(1<<20)*10) / 10
}
