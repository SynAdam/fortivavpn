package engine

import (
	"context"
	"fmt"
	"net"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"
)

// Dial opens a connection to addr ("host:port") through the running
// tunnel, by its routing rules, as a connection the TUN inbound takes would
// go. It is how the terminal build's local proxy port reaches the tunnel,
// since that build captures nothing (Options.Capture off). Only "tcp" is
// taken. ErrNotConnected when no tunnel is up.
func (e *Engine) Dial(ctx context.Context, network, addr string) (net.Conn, error) {
	switch network {
	case "tcp", "tcp4", "tcp6":
	default:
		return nil, fmt.Errorf("dial %s: only tcp goes through the tunnel this way", network)
	}
	inst := e.running().inst
	if inst == nil {
		return nil, ErrNotConnected
	}
	dest, err := xnet.ParseDestination("tcp:" + addr)
	if err != nil {
		return nil, err
	}
	return core.Dial(ctx, inst, dest)
}
