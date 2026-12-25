package engine

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"slices"
	"strconv"
	"sync/atomic"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

func TestLeftBehind(t *testing.T) {
	a := netip.MustParseAddr
	// Two interfaces: index 4 (Wi-Fi, say) and index 7 (mobile data).
	iface := map[netip.Addr]int{
		a("192.0.2.10"):    4,
		a("2001:db8:4::a"): 4,
		a("2001:db8:4::b"): 4,
		a("198.51.100.20"): 7,
		a("2001:db8:7::a"): 7,
	}
	noRoute := errors.New("no route")
	for _, tc := range []struct {
		what       string
		local, now netip.Addr
		nowErr     error
		want       bool
	}{
		{"the same network", a("192.0.2.10"), a("192.0.2.10"), nil, false},
		{"another address of the same interface", a("2001:db8:4::a"), a("2001:db8:4::b"), nil, false},
		{"the system now sends by another interface", a("192.0.2.10"), a("198.51.100.20"), nil, true},
		{"and back", a("2001:db8:7::a"), a("2001:db8:4::a"), nil, true},
		{"the socket's address is on no interface now", a("203.0.113.5"), a("192.0.2.10"), nil, true},
		{"no way to the address now", a("192.0.2.10"), netip.Addr{}, noRoute, true},
		{"a way out by an address of no interface", a("192.0.2.10"), a("203.0.113.9"), nil, true},
	} {
		if got := leftBehind(tc.local, tc.now, tc.nowErr, iface); got != tc.want {
			t.Errorf("%s: got %v, want %v", tc.what, got, tc.want)
		}
	}
}

// The list forgets a socket once it is closed.
func TestOpenTCPForgetsClosedSockets(t *testing.T) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	var conns []*net.TCPConn
	for range 3 {
		c, err := net.Dial("tcp", l.Addr().String())
		if err != nil {
			t.Fatal(err)
		}
		conns = append(conns, c.(*net.TCPConn))
		noteTCP(c.(*net.TCPConn), false)
	}
	defer conns[2].Close()
	conns[0].Close()
	conns[1].Close()
	open := openTCPConns(false)
	for i, c := range conns {
		if listed := slices.Contains(open, c); listed != (i == 2) {
			t.Errorf("socket %d listed %v", i, listed)
		}
	}
	if slices.Contains(openTCPConns(true), conns[2]) {
		t.Error("a socket that is not direct traffic's is listed as one")
	}
}

// holdWeb answers the doors' check, and on /hold sends a byte every 50 ms
// until the connection ends, as a download or a call that stays open.
func holdWeb(t *testing.T) (probe, addr string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/generate_204":
			w.WriteHeader(http.StatusNoContent)
		case "/hold":
			w.WriteHeader(http.StatusOK)
			w.(http.Flusher).Flush()
			tick := time.NewTicker(50 * time.Millisecond)
			defer tick.Stop()
			for {
				select {
				case <-r.Context().Done():
					return
				case <-tick.C:
					if _, err := w.Write([]byte("x")); err != nil {
						return
					}
					w.(http.Flusher).Flush()
				}
			}
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(func() {
		srv.CloseClientConnections()
		srv.Close()
	})
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204", srv.Listener.Addr().String()
}

// hold is one /hold download through the tunnel.
type hold struct {
	got   atomic.Int64
	ended chan error
}

// openHold starts a /hold download through a SOCKS inbound added to the
// running tunnel, which sniffs as the TUN inbound does. It goes to the
// door when target is an address no routing list holds, and direct when
// it is a private one.
func openHold(t *testing.T, e *Engine, target string) *hold {
	t.Helper()
	inst := e.running().inst
	if inst == nil {
		t.Fatal("no tunnel")
	}
	built, err := config.Build(context.Background(), config.Request{
		Link: "vless://" + testUUID + "@127.0.0.1:1?type=tcp&security=none",
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	port := freePort(t)
	if err := addInbound(inst, xray.Inbound{
		Tag: "socks" + strconv.Itoa(port), Protocol: "socks", Listen: "127.0.0.1", Port: port,
		Settings: xray.SocksSettings{Auth: "noauth"}, Sniffing: built.Tun.Sniffing,
	}); err != nil {
		t.Fatal(err)
	}
	proxy, _ := url.Parse("socks5://127.0.0.1:" + strconv.Itoa(port))
	client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}}
	req, err := http.NewRequest(http.MethodGet, "http://"+target+"/hold", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := client.Do(req)
	if err != nil {
		t.Fatalf("/hold through %s: %v", target, err)
	}
	t.Cleanup(func() { resp.Body.Close() })
	h := &hold{ended: make(chan error, 1)}
	go func() {
		buf := make([]byte, 64)
		for {
			n, err := resp.Body.Read(buf)
			h.got.Add(int64(n))
			if err != nil {
				h.ended <- err
				return
			}
		}
	}()
	h.flowing(t, "just opened")
	return h
}

// flowing fails unless the download goes on for half a second and brings 10
// more bytes, which is what holdWeb sends in that time. On a busy machine
// they may take up to 10 seconds. It fails at once when the download ends.
func (h *hold) flowing(t *testing.T, what string) {
	t.Helper()
	before, start := h.got.Load(), time.Now()
	for {
		time.Sleep(50 * time.Millisecond)
		select {
		case err := <-h.ended:
			t.Fatalf("%s: the download ended: %v", what, err)
		default:
		}
		got, took := h.got.Load()-before, time.Since(start)
		if got >= 10 && took >= 500*time.Millisecond {
			return
		}
		if took > 10*time.Second {
			t.Fatalf("%s: %d bytes in %v, want 10", what, got, took)
		}
	}
}

// ends fails unless the download ends within 10 seconds. One that is not
// closed goes on until the test ends.
func (h *hold) ends(t *testing.T, what string) {
	t.Helper()
	select {
	case <-h.ended:
	case <-time.After(10 * time.Second):
		t.Fatalf("%s: the download still runs", what)
	}
}

// moveOff makes the connections to the ports given read as on the previous
// network: a new socket to them finds no way out.
func moveOff(t *testing.T, ports ...int) {
	t.Helper()
	real := sourceNow
	t.Cleanup(func() { sourceNow = real })
	sourceNow = func(b Binder, remote netip.AddrPort) (netip.Addr, error) {
		if slices.Contains(ports, int(remote.Port())) {
			return netip.Addr{}, errors.New("no route now")
		}
		return real(b, remote)
	}
}

func portOf(t *testing.T, hostport string) int {
	t.Helper()
	_, p, err := net.SplitHostPort(hostport)
	if err != nil {
		t.Fatal(err)
	}
	port, _ := strconv.Atoi(p)
	return port
}

func linkPort(t *testing.T, link string) int {
	t.Helper()
	u, err := url.Parse(link)
	if err != nil {
		t.Fatal(err)
	}
	port, _ := strconv.Atoi(u.Port())
	return port
}

// With one door, a network change closes the door's connections that are
// on a network the system no longer sends to, and direct traffic's too,
// so their applications connect again. A change after which every
// connection is still on the network the system uses closes nothing.
func TestNetworkChangeClosesASingleDoorsConnections(t *testing.T) {
	probe, webAddr := holdWeb(t)
	link, closeDoor := door(t, webAddr)
	defer closeDoor()
	e := testEngine(probe)
	st, err := e.Connect(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected || st.Doors != 1 {
		t.Fatalf("state %s with %d doors (%s: %s), want one door", st.State, st.Doors, st.Reason, st.Error)
	}
	defer e.Disconnect()

	viaDoor := openHold(t, e, config.DefaultDNS)
	direct := openHold(t, e, webAddr)

	// Nothing moved: a wake, or a second reading of the same network.
	e.NetworkChanged()
	viaDoor.flowing(t, "door, nothing moved")
	direct.flowing(t, "direct, nothing moved")

	// The door's connection is on the previous network now.
	moveOff(t, linkPort(t, link))
	e.NetworkChanged()
	viaDoor.ends(t, "door, moved")
	direct.flowing(t, "direct, not moved")
	// The application connects again, through the same door.
	openHold(t, e, config.DefaultDNS).flowing(t, "door, after the move")

	// Direct traffic's connection is on the previous network now. The
	// test's door server dials the same web server, so its own connections
	// close too; only direct traffic's is checked.
	moveOff(t, portOf(t, webAddr))
	e.NetworkChanged()
	direct.ends(t, "direct, moved")
}

// A door group keeps its own connections over a network change, and
// measures its doors again instead; direct traffic's connections on the
// previous network close.
func TestNetworkChangeLeavesAGroupItsConnections(t *testing.T) {
	probe, webAddr := holdWeb(t)
	link, closeDoor := door(t, webAddr)
	defer closeDoor()
	e := testEngine(probe)
	st, err := e.Connect(config.Request{Link: link, Alternates: []string{link}})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected || st.Doors != 2 {
		t.Fatalf("state %s with %d doors (%s: %s), want a group of two", st.State, st.Doors, st.Reason, st.Error)
	}
	defer e.Disconnect()

	viaDoor := openHold(t, e, config.DefaultDNS)
	direct := openHold(t, e, webAddr)
	moveOff(t, linkPort(t, link), portOf(t, webAddr))
	e.NetworkChanged()
	direct.ends(t, "direct, moved")
	viaDoor.flowing(t, fmt.Sprintf("group of %d, moved", st.Doors))
}
