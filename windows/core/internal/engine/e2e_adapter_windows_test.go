//go:build windows

package engine

import (
	"context"
	"crypto/md5"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
	"unsafe"

	xlog "github.com/xtls/xray-core/common/log"
	"golang.org/x/sys/windows"
	"golang.zx2c4.com/wintun"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// TestWindowsAdapterIsTriedAgain makes the adapter refuse its first start,
// as PCs did: another adapter with the tunnel's name and GUID is still
// there, the way the one of a tunnel just closed can be for a moment. The
// connect waits it out (adapterBusy). Then the same refusal is taken for a
// PC whose Windows gives the adapter no IPv6 (adapterNoIPv6), which a
// hosted runner cannot be made into: the next try must go up on IPv4
// alone, with the resolvers the engine gives the adapter itself, and pages
// must load through it.
func TestWindowsAdapterIsTriedAgain(t *testing.T) {
	if os.Getenv("FORTIVA_WINDOWS_E2E") != "1" {
		t.Skip("set FORTIVA_WINDOWS_E2E=1 on a Windows PC whose network may be taken over, as an administrator")
	}
	logs := NewLogSink(os.Stderr, false)
	xlog.RegisterHandler(logs)
	link, closeDoor := internetDoor(t)
	defer closeDoor()
	binder, err := NewBinder(nil)
	if err != nil {
		t.Fatal(err)
	}
	e := New(Options{
		Capture: true,
		Resolve: func(ctx context.Context, host string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		},
		Binder: binder,
		Guard:  SystemGuard(),
		Logs:   logs,
	})
	defer e.Disconnect()
	t.Cleanup(func() { testHookAdapterRetry, testHookAdapterFault = nil, nil })

	// blocker makes the adapter the core would make, and returns what
	// removes it, once.
	blocker := func(t *testing.T) func() {
		t.Helper()
		sum := md5.Sum([]byte(config.Adapter.Name))
		guid := (*windows.GUID)(unsafe.Pointer(&sum[0]))
		deadline := time.Now().Add(10 * time.Second)
		for {
			a, err := wintun.CreateAdapter(config.Adapter.Name, "Fortiva e2e", guid)
			if err == nil {
				var once sync.Once
				remove := func() { once.Do(func() { _ = a.Close() }) }
				t.Cleanup(remove)
				return remove
			}
			// The adapter of the tunnel before can still be going away.
			if time.Now().After(deadline) {
				t.Fatalf("make the adapter that is in the way: %v", err)
			}
			time.Sleep(300 * time.Millisecond)
		}
	}
	connect := func(t *testing.T) {
		t.Helper()
		st, err := e.Connect(config.Request{Link: link})
		if err != nil {
			t.Fatal(err)
		}
		if st = settle(t, e, st.Seq); st.State != Connected {
			t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
		}
	}
	count := func(t *testing.T, script string) string {
		t.Helper()
		return strings.TrimSpace(powershell(t, script))
	}
	pageLoads := func(t *testing.T) {
		t.Helper()
		out, err := curl(t, "-sS", "-o", "NUL", "-w", "%{http_code}", "https://www.google.com/")
		if err != nil || out != "200" {
			t.Errorf("a page through the tunnel: %q, %v; want HTTP 200", out, err)
		}
	}
	// connectRefused connects while another adapter is in the place of the
	// tunnel's, and returns the refusals the core met. fault says what each
	// refusal means. The adapter in the way goes at the first one.
	//
	// Once, on a hosted runner, Windows did not refuse the second adapter,
	// and the connect had nothing to wait for. So a connect with no refusal
	// is taken down and made again, in up to 3 rounds. A core that opens the
	// adapter that is there, in place of making its own, is refused in no
	// round, so it fails.
	connectRefused := func(t *testing.T, fault func(error) adapterFault) []error {
		t.Helper()
		const rounds = 3
		for round := 1; round <= rounds; round++ {
			remove := blocker(t)
			var refused []error
			testHookAdapterFault = func(err error) adapterFault {
				refused = append(refused, err)
				return fault(err)
			}
			testHookAdapterRetry = func(int, adapterFault) { remove() }
			connect(t)
			t.Logf("round %d, refusals before the start: %v", round, refused)
			if len(refused) > 0 {
				return refused
			}
			t.Log(powershell(t, `Get-NetAdapter -Name Fortiva -IncludeHidden | Format-List InterfaceDescription, InterfaceGuid, Status | Out-String`))
			e.Disconnect()
			remove()
		}
		t.Fatalf("the adapter started with another one in its place in each of %d rounds; the core must make its own adapter and be refused", rounds)
		return nil
	}
	const ownIPv6 = `@(Get-NetIPAddress -InterfaceAlias Fortiva -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like 'fd66:*' }).Count`
	const ipv6Routes = `@(Get-NetRoute -InterfaceAlias Fortiva -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -in '::/1', '8000::/1' }).Count`

	t.Run("an adapter in the way is waited for", func(t *testing.T) {
		// Whatever happens here, the next subtest starts without this
		// tunnel. Its adapter would refuse the one the subtest makes.
		defer e.Disconnect()
		refused := connectRefused(t, adapterFaultOf)
		if !win32Is(refused[0], windows.ERROR_ALREADY_EXISTS) {
			t.Errorf("the first refusal: %v; PCs reported %q", refused[0], "Cannot create a file when that file already exists.")
		}
		if got := count(t, ownIPv6); got != "1" {
			t.Errorf("the adapter has %s of its IPv6 addresses, want 1", got)
		}
		pageLoads(t)
	})

	t.Run("an adapter without IPv6 goes up on IPv4 alone", func(t *testing.T) {
		defer e.Disconnect()
		connectRefused(t, func(error) adapterFault { return adapterNoIPv6 })
		t.Log(powershell(t, `Get-NetIPAddress -InterfaceAlias Fortiva | Format-Table IPAddress, PrefixLength -AutoSize | Out-String
Get-NetRoute -InterfaceAlias Fortiva | Format-Table DestinationPrefix, NextHop -AutoSize | Out-String
Get-DnsClientServerAddress -InterfaceAlias Fortiva | Format-Table AddressFamily, ServerAddresses -AutoSize | Out-String`))
		if got := count(t, ownIPv6); got != "0" {
			t.Errorf("the adapter has %s IPv6 addresses of the tunnel's, want none", got)
		}
		if got := count(t, ipv6Routes); got != "0" {
			t.Errorf("the adapter has %s IPv6 routes of the tunnel's, want none", got)
		}
		if got := count(t, `(Get-DnsClientServerAddress -InterfaceAlias Fortiva -AddressFamily IPv4).ServerAddresses -join ','`); got == "" {
			t.Error("the adapter has no IPv4 resolver, so no name can be looked up")
		}
		// The filters let lookups go only through the tunnel, so a page
		// that loads was looked up with the resolvers the engine gave.
		pageLoads(t)
		e.Disconnect()
		if _, err := net.InterfaceByName(config.Adapter.Name); err == nil {
			t.Error("the adapter is still there after the disconnect")
		}
	})
}
