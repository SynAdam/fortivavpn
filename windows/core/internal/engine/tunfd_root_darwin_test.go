//go:build darwin && !ios

package engine

import (
	"bufio"
	"fmt"
	"net"
	"os"
	"os/exec"
	"runtime"
	"strings"
	"testing"
	"time"

	"golang.org/x/sys/unix"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The packet path of tunfd_darwin_test.go on a real utun interface, the
// kind NetworkExtension gives the iOS extension, with the Mac's own
// sockets as the apps. It opens the utun the way NetworkExtension does and
// hands the descriptor to Attach, and routes only documentation addresses
// into it, so the Mac's own traffic is not touched.
//
// It needs root and changes the routing table, so it runs only with
// FORTIVA_UTUN_TEST=1 under sudo:
//
//	sudo FORTIVA_UTUN_TEST=1 go test ./internal/engine -run Utun -count=1
//
// With the iOS core (-modfile=../../ios/core/.src/go.ios.mod -tags
// fortiva_nogpl) it also checks that IPv6 is refused at once and that the
// descriptor survives five starts in one process.

// openUtun makes a utun interface, as NetworkExtension does for an
// extension, and returns its descriptor and name.
func openUtun(t *testing.T) (int, string) {
	t.Helper()
	fd, err := unix.Socket(unix.AF_SYSTEM, unix.SOCK_DGRAM, 2) // SYSPROTO_CONTROL
	if err != nil {
		t.Fatal(err)
	}
	info := &unix.CtlInfo{}
	copy(info.Name[:], "com.apple.net.utun_control")
	if err := unix.IoctlCtlInfo(fd, info); err != nil {
		unix.Close(fd)
		t.Fatal(err)
	}
	// Unit 0 takes the next free utun.
	if err := unix.Connect(fd, &unix.SockaddrCtl{ID: info.Id, Unit: 0}); err != nil {
		unix.Close(fd)
		t.Fatal(err)
	}
	name, err := unix.GetsockoptString(fd, 2, 2) // SYSPROTO_CONTROL, UTUN_OPT_IFNAME
	if err != nil {
		unix.Close(fd)
		t.Fatal(err)
	}
	// Closing the descriptor removes the interface and its routes.
	t.Cleanup(func() { unix.Close(fd) })
	return fd, name
}

func run(t *testing.T, name string, args ...string) {
	t.Helper()
	if out, err := exec.Command(name, args...).CombinedOutput(); err != nil {
		t.Fatalf("%s %s: %v\n%s", name, strings.Join(args, " "), err, out)
	}
}

func TestUtunCarriesThePacketPath(t *testing.T) {
	if os.Getenv("FORTIVA_UTUN_TEST") != "1" || os.Geteuid() != 0 {
		t.Skip("needs root and FORTIVA_UTUN_TEST=1: it adds a utun and routes")
	}
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	fd, name := openUtun(t)
	// What the extension's NEPacketTunnelNetworkSettings would set, for
	// documentation addresses only.
	run(t, "ifconfig", name, "inet", clientIPv4.String(), farIPv4.String(), "up")
	run(t, "ifconfig", name, "inet6", clientIPv6.String(), "prefixlen", "126")
	run(t, "route", "-n", "add", "-host", resolver, "-interface", name)
	run(t, "route", "-n", "add", "-inet6", "2001:db8::/32", "-interface", name)

	e := iosEngine(url)
	e.opts.Adapter = func() config.AdapterSpec {
		a := config.IOSAdapter
		a.Name = name
		return a
	}
	rounds := 1
	for round := 0; round < rounds; round++ {
		if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
			t.Fatalf("round %d, Prepare: %v %+v", round, err, st)
		}
		if _, err := e.Attach(fd); err != nil {
			t.Fatalf("round %d, Attach: %v", round, err)
		}
		e.mu.Lock()
		iosCore := e.closesCopy
		e.mu.Unlock()
		if wantIOSCore && !iosCore {
			t.Fatal("built with fortiva_nogpl, but the core is not the iOS one")
		}
		if iosCore {
			rounds = 5
		}

		// The Mac's own connection, routed into the utun, reaches the web
		// server through the door.
		conn, err := net.DialTimeout("tcp", resolver+":53", 5*time.Second)
		if err != nil {
			t.Fatalf("round %d: dial through the utun: %v", round, err)
		}
		_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
		fmt.Fprintf(conn, "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n")
		line, err := bufio.NewReader(conn).ReadString('\n')
		conn.Close()
		if err != nil || !strings.Contains(line, "204") {
			t.Fatalf("round %d: through the utun: %q %v", round, line, err)
		}

		if iosCore {
			start := time.Now()
			conn, err := net.DialTimeout("tcp6", "[2001:db8::10]:443", 5*time.Second)
			if err == nil {
				conn.Close()
				t.Fatalf("round %d: an IPv6 connection was accepted", round)
			}
			if took := time.Since(start); took > 100*time.Millisecond {
				t.Fatalf("round %d: IPv6 was refused after %v: %v", round, took, err)
			}
		}

		e.Disconnect()
		runtime.GC()
		runtime.GC()
		if _, err := unix.FcntlInt(uintptr(fd), unix.F_GETFD, 0); err != nil {
			t.Fatalf("round %d: the utun descriptor was closed: %v", round, err)
		}
	}
}
