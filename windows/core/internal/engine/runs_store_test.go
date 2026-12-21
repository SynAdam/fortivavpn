package engine

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/tunnelend"
)

// The service's own store behind the engine, as cmd/fortiva-core wires it.
// The Windows e2e workflow runs this on Windows too, where the file is
// replaced on NTFS at each change and the boot time is Windows' own.
func TestTheServiceKeepsATunnelsEndAcrossItsStarts(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	boot := tunnelend.BootTime()
	if !boot.IsZero() && (!boot.Before(time.Now()) || time.Since(boot) > 400*24*time.Hour) {
		t.Fatalf("the system started at %v, which cannot be", boot)
	}
	path := filepath.Join(t.TempDir(), tunnelend.File)
	store := tunnelend.Open(path, "test", boot, t.Logf)
	e := runsEngine(url, store)

	connected(t, e, link)
	e.Disconnect()
	connected(t, e, link)
	e.SignedOut()

	// The next start of the service, on the same boot, gives both.
	ends := tunnelend.Open(path, "test", boot, t.Logf).Unfiled()
	if len(ends) != 2 {
		t.Fatalf("ends %v, want the disconnect and the sign-out", ends)
	}
	if ends[0]["reason"] != "" || ends[1]["reason"] != ReasonSignedOut {
		t.Errorf("reasons %q and %q, want none and %q", ends[0]["reason"], ends[1]["reason"], ReasonSignedOut)
	}

	again := tunnelend.Open(path, "test", boot, t.Logf)
	again.Filed([]string{ends[0]["id"].(string), ends[1]["id"].(string)})
	if left := tunnelend.Open(path, "test", boot, t.Logf).Unfiled(); len(left) != 0 {
		t.Fatalf("filed, still kept: %v", left)
	}
}
