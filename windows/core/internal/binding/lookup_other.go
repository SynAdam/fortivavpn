//go:build (!ios && !darwin) || !cgo

package binding

import (
	"context"
	"errors"
	"net/netip"
)

// haveScopedLookup: this build has no lookup on one interface.
const haveScopedLookup = false

// lookupOnInterface has no scoped lookup to make here: only the iOS build
// (darwin, with cgo) binds its door checks to an interface. The checks'
// resolver then asks the system's resolvers (checkResolver).
func lookupOnInterface(context.Context, string, int) ([]netip.Addr, error) {
	return nil, errors.New("no lookup on one interface in this build")
}
