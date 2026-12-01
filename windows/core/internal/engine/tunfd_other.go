//go:build !darwin

package engine

import (
	"errors"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// addTunInbound refuses away from iOS and macOS: only the darwin TUN
// inbound takes a descriptor it did not open (Engine.Attach).
func addTunInbound(*core.Instance, xray.Inbound, int) (int, bool, error) {
	return -1, false, errors.New("a tunnel descriptor is taken only on iOS and macOS")
}

// clearTunFd has nothing to clear away from iOS and macOS.
func clearTunFd() {}
