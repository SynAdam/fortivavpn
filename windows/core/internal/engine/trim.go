package engine

import (
	"context"
	"time"

	"github.com/xtls/xray-core/features/inbound"
	"github.com/xtls/xray-core/proxy"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// idleCloser is the TUN inbound of the iOS core, which lists its open TCP
// connections and ends the idlest when asked
// (ios/core/patches/xray-tun-trim-idle.patch). The TUN inbound of the
// desktop core lists none and has no such method.
type idleCloser interface {
	CloseIdle(idle time.Duration, most int) (closed, open int)
}

// tcpCounter is the TUN inbound of the iOS core, which counts its TCP
// connections (ios/core/patches/xray-tun-trim-idle.patch). The desktop
// core's has no such method.
type tcpCounter interface {
	TCPCounts() (open int, refused, watchClosed uint64)
}

// TCPCounts is what the running tunnel's TUN inbound counts on the iOS
// core: Open, the TCP connections open through it now; Refused, the SYNs
// it dropped at its limit of connections at once; and LimitClosed, the
// idle connections it ended by itself near that limit. The last two count
// from the tunnel's start.
type TCPCounts struct {
	Open                 int
	Refused, LimitClosed uint64
}

// TCPCounts answers the running tunnel's counts, with ok false when no
// tunnel is up or the core's TUN inbound counts nothing, as the desktop
// core's.
func (e *Engine) TCPCounts() (c TCPCounts, ok bool) {
	counter, ok := e.tunInbound().(tcpCounter)
	if !ok {
		return TCPCounts{}, false
	}
	c.Open, c.Refused, c.LimitClosed = counter.TCPCounts()
	return c, true
}

// tunInbound is the running tunnel's TUN inbound, or nil.
func (e *Engine) tunInbound() proxy.Inbound {
	run := e.running()
	if run.inst == nil {
		return nil
	}
	m, ok := run.inst.GetFeature(inbound.ManagerType()).(inbound.Manager)
	if !ok {
		return nil
	}
	h, err := m.GetHandler(context.Background(), config.TunTag)
	if err != nil {
		return nil
	}
	holder, ok := h.(interface{ GetInbound() proxy.Inbound })
	if !ok {
		return nil
	}
	return holder.GetInbound()
}

// CloseIdle ends at most most of the TCP connections open through the
// running tunnel's TUN inbound that have carried nothing for idle or
// longer, the idlest first, and waits up to a second for them to end. It
// answers how many it ended and how many were open.
//
// The iOS extension asks for it when its memory nears iOS's limit (the
// binding's call "trimMemory", issue #524). Nothing else calls it: the
// desktop service has no such call (internal/calls), so Windows and macOS
// never run it. With no tunnel up, or on a core whose TUN inbound lists no
// connections, as the desktop core's, it ends nothing and answers 0 and 0.
func (e *Engine) CloseIdle(idle time.Duration, most int) (closed, open int) {
	closer, ok := e.tunInbound().(idleCloser)
	if !ok {
		return 0, 0
	}
	closed, open = closer.CloseIdle(idle, most)
	if closed > 0 {
		e.opts.Logs.Printf("[engine] closed %d of %d open connections idle %v or longer", closed, open, idle)
	}
	return closed, open
}
