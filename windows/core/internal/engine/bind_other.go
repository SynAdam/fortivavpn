//go:build !windows && !linux && (!darwin || ios)

package engine

// NewBinder returns nil where nothing needs binding. Away from Windows,
// macOS and Linux the core runs without a TUN adapter, so it has nothing
// to keep off it. On iOS the system does it: the sockets of a packet
// tunnel extension never go through the extension's own tunnel.
func NewBinder(func()) (Binder, error) { return nil, nil }
