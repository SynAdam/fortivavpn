//go:build !windows

package engine

import "errors"

// adapterFaultOf is final away from Windows: the macOS core names each utun
// itself, and the iOS extension and the router have no such refusals to
// wait out.
func adapterFaultOf(error) adapterFault { return adapterFinal }

// setAdapterDNS is never needed away from Windows, where no try leaves
// IPv6 out (adapterFaultOf).
func setAdapterDNS(string, []string) error {
	return errors.New("the engine gives resolvers to an adapter only on Windows")
}
