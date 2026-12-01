//go:build !darwin || ios

package engine

import "github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"

// NewHost returns nil away from macOS: the TUN inbound sets up all Windows
// and the router need by itself. On iOS the extension sets the routes and
// the resolvers itself, with NEPacketTunnelNetworkSettings.
func NewHost() Host { return nil }

// PlatformAdapter is nil away from macOS: the engine's default, the Wintun
// adapter, is the one Windows captures with. The iOS binding passes
// config.IOSAdapter itself.
var PlatformAdapter func() config.AdapterSpec
