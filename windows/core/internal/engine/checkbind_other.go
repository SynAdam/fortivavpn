//go:build !ios && !darwin

package engine

// checkBindSupported: only Apple's systems bind door checks to an
// interface (checkbind.go). Elsewhere the core runs in a process the
// tunnel leaves out, or binds every socket with its Binder.
const checkBindSupported = false

func bindSocket(int, string, int) error { return errCheckBindUnsupported }

// BoundLeavesOn is false where checks are never bound.
func BoundLeavesOn(int) bool { return false }
