package engine

import (
	"context"
	"errors"
	"net/netip"
	"syscall"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/inbound"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// adapterTries is how many times a connect starts the TUN inbound, which
// makes the adapter, before the connect fails.
const adapterTries = 3

// adapterFault is what a failed start of the adapter says about the next
// try (adapterFaultOf).
type adapterFault int

const (
	// adapterFinal: another try would fail the same way.
	adapterFinal adapterFault = iota
	// adapterBusy: try again after a wait. On Windows, the adapter of the
	// tunnel before can take a moment to go, and until it has, the new one,
	// which has its name and GUID, is refused ("Cannot create a file when
	// that file already exists"). The core never opens the old one in its
	// place (android/core/patches/xray-windows-adapter.patch). The other
	// refusals seen there also passed on a later connect.
	adapterBusy
	// adapterNoIPv6: Windows gave the new adapter no IPv6, so its IPv6
	// routes were refused ("Element not found"), and no network has an
	// IPv6 default route that traffic could leave by around the tunnel.
	// Try again at once with IPv4 alone.
	adapterNoIPv6
)

// testHookAdapterRetry runs before each new try of the adapter, with the
// try that failed and its fault. Only the Windows end-to-end test sets it.
var testHookAdapterRetry func(try int, fault adapterFault)

// testHookAdapterFault, when set, decides the fault in place of the
// platform (adapterFaultOf). Only the Windows end-to-end test sets it.
var testHookAdapterFault func(err error) adapterFault

// adapterTry is the next start of the adapter.
type adapterTry struct {
	tun xray.Inbound
	// dns are the resolvers the engine gives the adapter itself after the
	// start (ipv4Only).
	dns  []string
	wait time.Duration
	// ipv4 is whether this try leaves IPv6 out.
	ipv4 bool
}

// nextAdapterTry returns the try after try, counted from 1, which failed
// with fault on tun. ok is false when there is to be no other try.
func nextAdapterTry(try int, tun xray.Inbound, fault adapterFault) (next adapterTry, ok bool) {
	if try >= adapterTries || fault == adapterFinal {
		return adapterTry{}, false
	}
	if fault == adapterNoIPv6 {
		if v4, dns, changed := ipv4Only(tun); changed {
			return adapterTry{tun: v4, dns: dns, ipv4: true}, true
		}
	}
	return adapterTry{tun: tun, wait: time.Duration(try) * time.Second}, true
}

// ipv4Only is tun without its IPv6 addresses and routes, for a system that
// gives the adapter no IPv6. changed is false when tun has none.
//
// The resolvers, which are IPv4 (config.dnsServers), leave the inbound
// too and come back as dns: the core gives the adapter its resolvers for
// IPv6 as well, which could fail where the adapter has no IPv6, so the
// engine gives them for IPv4 alone (setAdapterDNS).
func ipv4Only(tun xray.Inbound) (out xray.Inbound, dns []string, changed bool) {
	settings, ok := tun.Settings.(xray.TunSettings)
	if !ok {
		return tun, nil, false
	}
	spec := config.AdapterSpec{Address: settings.Gateway, Routes: settings.AutoSystemRoutingTable}.WithoutIPv6()
	if len(spec.Address) == len(settings.Gateway) && len(spec.Routes) == len(settings.AutoSystemRoutingTable) {
		return tun, nil, false
	}
	for _, s := range settings.DNS {
		if a, err := netip.ParseAddr(s); err == nil && a.Is4() {
			dns = append(dns, s)
		}
	}
	settings.Gateway, settings.AutoSystemRoutingTable, settings.DNS = spec.Address, spec.Routes, nil
	tun.Settings = settings
	return tun, dns, true
}

// addAdapter starts p's TUN inbound, which makes the adapter, and tries
// again as the platform's fault says (adapterFaultOf): at most
// adapterTries times, unless p's attempt is replaced or stopped. Each
// failed start has closed what it made; its inbound is taken out of the
// instance, so that the next one can have its tag.
func (e *Engine) addAdapter(p *prepared) error {
	this := adapterTry{tun: p.built.Tun}
	for try := 1; ; try++ {
		err := addInbound(p.inst, this.tun)
		if err == nil && len(this.dns) > 0 {
			err = setAdapterDNS(p.adapter.Name, this.dns)
		}
		if err == nil {
			if try > 1 {
				e.opts.Logs.Printf("[engine] the adapter started on try %d", try)
			}
			return nil
		}
		removeInbound(p.inst, this.tun.Tag)
		fault := adapterFaultOf(err)
		if testHookAdapterFault != nil {
			fault = testHookAdapterFault(err)
		}
		next, ok := nextAdapterTry(try, this.tun, fault)
		if !ok || p.ctx.Err() != nil {
			return err
		}
		if next.ipv4 {
			e.opts.Logs.Printf("[engine] the adapter has no IPv6 (%v); capturing IPv4 alone", err)
			p.adapter = p.adapter.WithoutIPv6()
		} else {
			e.opts.Logs.Printf("[engine] the adapter did not start (%v); trying again in %v", err, next.wait)
		}
		if testHookAdapterRetry != nil {
			testHookAdapterRetry(try, fault)
		}
		select {
		case <-p.ctx.Done():
			return err
		case <-time.After(next.wait):
		}
		this = next
	}
}

// win32Is reports whether err carries the Windows error code, as Win32
// gives it or in the HRESULT form (HRESULT_FROM_WIN32), which wintun
// gives: a refused adapter came back as 0x800700B7, not as
// ERROR_ALREADY_EXISTS (183).
func win32Is(err error, code syscall.Errno) bool {
	var e syscall.Errno
	if !errors.As(err, &e) {
		return false
	}
	return e == code || e == 0x80070000|code&0xFFFF
}

// removeInbound takes the inbound tagged tag out of inst, closing what it
// holds. A failed start stays in the instance under its tag otherwise.
func removeInbound(inst *core.Instance, tag string) {
	if m, ok := inst.GetFeature(inbound.ManagerType()).(inbound.Manager); ok {
		_ = m.RemoveHandler(context.Background(), tag)
	}
}
