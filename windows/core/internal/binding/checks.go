package binding

import (
	"context"
	"encoding/json"
	"math"
	"net"
	"net/netip"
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
// are the numbers engine/footprint_darwin_test.go reads on a Mac.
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
	return map[string]any{
		"heap_mib":   mib(objects + unused),
		"stacks_mib": mib(stacks),
		"go_mib":     mib(mapped),
		"goroutines": value(5),
	}
}

// mib is bytes in MiB, to one decimal.
func mib(bytes uint64) float64 {
	return math.Round(float64(bytes)/(1<<20)*10) / 10
}
