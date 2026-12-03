//go:build darwin && !ios

package engine

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"syscall"
	"testing"

	"golang.org/x/sys/unix"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// boundTo reads which interface a socket is bound to, for each family.
func boundTo(t *testing.T, c syscall.Conn) (v4, v6 int) {
	t.Helper()
	raw, err := c.SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	_ = raw.Control(func(fd uintptr) {
		v4, _ = unix.GetsockoptInt(int(fd), unix.IPPROTO_IP, unix.IP_BOUND_IF)
		v6, _ = unix.GetsockoptInt(int(fd), unix.IPPROTO_IPV6, unix.IPV6_BOUND_IF)
	})
	return v4, v6
}

// loopbackIndex is lo0's index: an interface every Mac has, so the test
// needs no network.
func loopbackIndex(t *testing.T) int {
	t.Helper()
	iface, err := net.InterfaceByName("lo0")
	if err != nil {
		t.Skip("no lo0")
	}
	return iface.Index
}

// The hook binds the sockets a check opens, of both families, to the
// interface, and leaves a socket to a loopback address alone.
func TestCheckControlBindsSockets(t *testing.T) {
	index := loopbackIndex(t)
	if err := BindChecks(index, nil); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { setCheckBinding(0, nil) })

	lc := net.ListenConfig{Control: checkControl}
	for _, network := range []string{"udp4", "udp6"} {
		conn, err := lc.ListenPacket(context.Background(), network, "")
		if err != nil {
			t.Fatalf("%s: %v", network, err)
		}
		v4, v6 := boundTo(t, conn.(syscall.Conn))
		_ = conn.Close()
		if network == "udp4" && v4 != index {
			t.Errorf("udp4 socket bound to %d, want %d", v4, index)
		}
		if network == "udp6" && v6 != index {
			t.Errorf("udp6 socket bound to %d, want %d", v6, index)
		}
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	d := net.Dialer{Control: checkControl}
	conn, err := d.Dial("tcp4", ln.Addr().String())
	if err != nil {
		t.Fatalf("a loopback connection while bound: %v", err)
	}
	v4, _ := boundTo(t, conn.(syscall.Conn))
	_ = conn.Close()
	if v4 != 0 {
		t.Errorf("a loopback socket was bound to %d", v4)
	}

	setCheckBinding(0, nil)
	conn2, err := lc.ListenPacket(context.Background(), "udp4", "")
	if err != nil {
		t.Fatal(err)
	}
	if v4, _ := boundTo(t, conn2.(syscall.Conn)); v4 != 0 {
		t.Errorf("unbound, a socket was bound to %d", v4)
	}
	_ = conn2.Close()
}

// A socket bound to the interface that holds the default route leaves on
// it; one bound to lo0 has no way out at all; index 0 is no binding.
func TestBoundLeavesOn(t *testing.T) {
	if BoundLeavesOn(0) || BoundLeavesOn(-3) {
		t.Error("no interface should never count as leaving on one")
	}
	if BoundLeavesOn(loopbackIndex(t)) {
		t.Error("lo0 has no way to a documentation address")
	}
	index := pickDefaultRoute(routes(unix.AF_INET), interfaceName)
	if index == 0 {
		index = pickDefaultRoute(routes(unix.AF_INET6), interfaceName)
	}
	if index == 0 {
		t.Skip("this Mac has no network with a default route")
	}
	if !BoundLeavesOn(index) {
		t.Errorf("a socket bound to the default route's interface (index %d) did not leave on it", index)
	}
}

// ownAddress is an IPv4 address of this Mac that is not a loopback one,
// and an interface with no IPv4 route at all (gif0 or stf0, which every
// Mac has and none uses).
func ownAddress(t *testing.T) (addr string, routeless int) {
	t.Helper()
	ifaces, _ := net.Interfaces()
	for _, iface := range ifaces {
		if iface.Name == "gif0" || iface.Name == "stf0" {
			routeless = iface.Index
		}
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 || addr != "" {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, a := range addrs {
			if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil && !n.IP.IsLinkLocalUnicast() {
				addr = n.IP.String()
				break
			}
		}
	}
	if addr == "" || routeless == 0 {
		t.Skip("needs an IPv4 address on a network and gif0 or stf0")
	}
	return addr, routeless
}

// Once the hook is installed, the core's own dials in a check go through
// it: a door on this Mac's own address answers while the checks are
// unbound, and cannot be reached with them bound to an interface that has
// no route. Installed after the NAT64 dialer, as some tests here do, the
// hook still runs.
func TestInstalledHookBindsTheCoresCheckDials(t *testing.T) {
	addr, routeless := ownAddress(t)
	InstallNAT64()
	InstallCheckBinding()
	t.Cleanup(func() { setCheckBinding(0, nil) })

	url, target, _ := web(t)
	port := freePort(t)
	inst, err := startInstance(&xray.Config{
		Inbounds: []xray.Inbound{{
			Tag: "door", Protocol: "vless", Listen: addr, Port: port,
			Settings: map[string]any{"clients": []any{map[string]any{"id": testUUID}}, "decryption": "none"},
		}},
		Outbounds: []xray.Outbound{{Tag: "out", Protocol: "freedom", Settings: map[string]any{
			"redirect":   target,
			"finalRules": []any{map[string]any{"action": "allow"}},
		}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()
	link := fmt.Sprintf("vless://%s@%s:%d?type=tcp&security=none&encryption=none#own", testUUID, addr, port)
	e := testEngine(url)

	if ms := e.RealPing(context.Background(), link); ms < 0 {
		t.Fatalf("unbound, the check did not reach a door on this Mac")
	}
	if err := BindChecks(routeless, nil); err != nil {
		t.Fatal(err)
	}
	if ms := e.RealPing(context.Background(), link); ms >= 0 {
		t.Fatalf("bound to an interface with no route, the check still reached the door (%d ms): the hook did not run", ms)
	}
	if outcome, _ := e.tcpReach(context.Background(), addr, port); outcome == "ok" {
		t.Fatalf("bound to an interface with no route, the plain connection still connected")
	}
}

// The control fetch takes the checks' binding: a site on this Mac's own
// address answers while the checks are unbound, and cannot be reached
// with them bound to an interface that has no route.
func TestReachTakesTheChecksBinding(t *testing.T) {
	addr, routeless := ownAddress(t)
	t.Cleanup(func() { setCheckBinding(0, nil) })
	l, err := net.Listen("tcp", net.JoinHostPort(addr, "0"))
	if err != nil {
		t.Fatal(err)
	}
	srv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	})}
	go func() { _ = srv.Serve(l) }()
	t.Cleanup(func() { _ = srv.Close() })
	site := "http://" + l.Addr().String() + "/generate_204"
	wait := int64(1500)

	out, err := Reach(context.Background(), ReachRequest{URLs: []string{site}, TimeoutMs: &wait})
	if err != nil || out["ok"] != true {
		t.Fatalf("unbound, the fetch did not reach a site on this Mac: %v %v", out["ok"], err)
	}
	if err := BindChecks(routeless, nil); err != nil {
		t.Fatal(err)
	}
	out, err = Reach(context.Background(), ReachRequest{URLs: []string{site}, TimeoutMs: &wait})
	if err != nil || out["ok"] != false {
		t.Fatalf("bound to an interface with no route, the fetch still reached the site: %v %v", out["ok"], err)
	}
}
