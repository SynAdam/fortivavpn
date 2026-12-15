package engine

import (
	"context"
	"fmt"
	"reflect"
	"syscall"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

func windowsTun(t *testing.T, dns ...string) xray.Inbound {
	t.Helper()
	built, err := config.BuildWith(context.Background(), config.Request{
		Link: "vless://" + testUUID + "@192.0.2.1:443?type=tcp&security=none&encryption=none#doc",
		DNS:  dns,
	}, nil, config.Adapter)
	if err != nil {
		t.Fatal(err)
	}
	return built.Tun
}

// A refusal that passes later is tried again after a wait that grows, up
// to adapterTries starts in all, with the same inbound.
func TestABusyAdapterIsTriedAgainLater(t *testing.T) {
	tun := windowsTun(t)
	var waits []time.Duration
	for try := 1; ; try++ {
		next, ok := nextAdapterTry(try, tun, adapterBusy)
		if !ok {
			break
		}
		if next.ipv4 || next.dns != nil || !reflect.DeepEqual(next.tun, tun) {
			t.Fatalf("try %d changed the inbound: %+v", try+1, next)
		}
		waits = append(waits, next.wait)
	}
	if want := []time.Duration{time.Second, 2 * time.Second}; !reflect.DeepEqual(waits, want) {
		t.Errorf("waits %v, want %v (%d starts in all)", waits, want, adapterTries)
	}
	if _, ok := nextAdapterTry(1, tun, adapterFinal); ok {
		t.Error("a final refusal was tried again")
	}
}

// Without IPv6, the next try comes at once with the IPv4 addresses and
// routes, and the resolvers, which are IPv4 (config.dnsServers), for the
// engine to give the adapter.
func TestAnAdapterWithoutIPv6IsTriedOnIPv4Alone(t *testing.T) {
	tun := windowsTun(t, "192.0.2.53", "198.51.100.53")
	before := tun.Settings.(xray.TunSettings)
	if len(before.Gateway) != 2 || len(before.AutoSystemRoutingTable) != 4 {
		t.Fatalf("the Windows inbound should hold both families: %+v", before)
	}

	next, ok := nextAdapterTry(1, tun, adapterNoIPv6)
	if !ok || !next.ipv4 || next.wait != 0 {
		t.Fatalf("got %+v, %v; want an IPv4 try at once", next, ok)
	}
	got := next.tun.Settings.(xray.TunSettings)
	if want := []string{"10.102.111.1/30"}; !reflect.DeepEqual(got.Gateway, want) {
		t.Errorf("addresses %v, want %v", got.Gateway, want)
	}
	if want := []string{"0.0.0.0/1", "128.0.0.0/1"}; !reflect.DeepEqual(got.AutoSystemRoutingTable, want) {
		t.Errorf("routes %v, want %v", got.AutoSystemRoutingTable, want)
	}
	if got.DNS != nil {
		t.Errorf("the core would give the adapter resolvers for IPv6 too: %v", got.DNS)
	}
	if want := []string{"192.0.2.53", "198.51.100.53"}; !reflect.DeepEqual(next.dns, want) {
		t.Errorf("resolvers for the engine %v, want %v", next.dns, want)
	}
	if after := tun.Settings.(xray.TunSettings); !reflect.DeepEqual(after, before) {
		t.Errorf("the first inbound changed: %+v", after)
	}

	// Already on IPv4 alone, the same fault waits like any other.
	again, ok := nextAdapterTry(2, next.tun, adapterNoIPv6)
	if !ok || again.ipv4 || again.wait != 2*time.Second {
		t.Errorf("a second refusal on IPv4: %+v, %v; want a wait of 2s", again, ok)
	}
	if _, ok := nextAdapterTry(adapterTries, next.tun, adapterNoIPv6); ok {
		t.Errorf("tried more than %d times", adapterTries)
	}
}

// Win32 gives ERROR_ALREADY_EXISTS as 183; wintun gave it as 0x800700B7,
// the HRESULT form, and a check for 183 alone missed it on Windows.
func TestAWindowsCodeIsFoundInEitherForm(t *testing.T) {
	const alreadyExists syscall.Errno = 183
	for _, tc := range []struct {
		err  error
		want bool
	}{
		{fmt.Errorf("failed to start proxy > %w", syscall.Errno(183)), true},
		{fmt.Errorf("failed to start proxy > %w", syscall.Errno(0x800700B7)), true},
		{fmt.Errorf("failed to start proxy > %w", syscall.Errno(0x80070002)), false},
		{fmt.Errorf("failed to start proxy > %w", syscall.Errno(0x800400B7)), false},
		{fmt.Errorf("failed to start proxy > %v", syscall.Errno(183)), false},
	} {
		if got := win32Is(tc.err, alreadyExists); got != tc.want {
			t.Errorf("win32Is(%#v) = %v, want %v", tc.err, got, tc.want)
		}
	}
}
