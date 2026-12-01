//go:build ios || darwin

package engine

import (
	"fmt"
	"os"
	"strconv"
	"sync"

	"github.com/xtls/xray-core/common/platform"
	"github.com/xtls/xray-core/core"
	"golang.org/x/sys/unix"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// tunFdMu makes TUN inbounds that take a descriptor start one at a time.
// The descriptor reaches the inbound through the process's environment
// (xray.tun.fd), which the inbound reads as it starts. The variable is set
// from Go, with os.Setenv: a C setenv after the Go runtime has started is
// not seen by os.Getenv.
var tunFdMu sync.Mutex

// addTunInbound adds the TUN inbound in to inst on a copy of the utun
// descriptor fd (Engine.Attach), and returns the copy's number.
//
// The iOS core takes the copy as its inbound starts: it clears the
// variable and closes the copy when the inbound closes
// (ios/core/patches/xray-tun-fd-close.patch). closes reports that it did.
// A core without that patch leaves the copy to a Go finalizer, which may
// close the number after it has been given to something else; only tests
// run Attach on such a core. After a failure, a copy the core never took
// is closed here.
func addTunInbound(inst *core.Instance, in xray.Inbound, fd int) (copied int, closes bool, err error) {
	built, err := inboundConfig(in)
	if err != nil {
		return -1, false, err
	}
	tunFdMu.Lock()
	defer tunFdMu.Unlock()

	dup, err := unix.Dup(fd)
	if err != nil {
		return -1, false, fmt.Errorf("copy the tunnel's descriptor: %w", err)
	}
	unix.CloseOnExec(dup)
	if err := os.Setenv(platform.TunFdKey, strconv.Itoa(dup)); err != nil {
		_ = unix.Close(dup)
		return -1, false, err
	}
	// A panic in the core leaves no copy behind that the core never took.
	// One it took goes with the instance, when the inbound was added before
	// the panic (Engine.cleanUp closes the instance).
	added := false
	defer func() {
		if !added {
			if _, untaken := os.LookupEnv(platform.TunFdKey); untaken {
				_ = unix.Close(dup)
			}
			_ = os.Unsetenv(platform.TunFdKey)
		}
	}()
	err = core.AddInboundHandler(inst, built)
	added = true
	_, untaken := os.LookupEnv(platform.TunFdKey)
	_ = os.Unsetenv(platform.TunFdKey)
	if err != nil {
		if untaken {
			_ = unix.Close(dup)
		}
		return -1, false, err
	}
	return dup, !untaken, nil
}

// clearTunFd removes a descriptor a reused process may have left in the
// environment, under either of the names the core reads.
func clearTunFd() {
	tunFdMu.Lock()
	defer tunFdMu.Unlock()
	_ = os.Unsetenv(platform.TunFdKey)
	_ = os.Unsetenv(platform.NormalizeEnvName(platform.TunFdKey))
}
