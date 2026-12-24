//go:build darwin && !ios

package engine

import (
	"bufio"
	"context"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The iOS extension asks the core to end the idlest connections when its
// memory nears iOS's limit (the binding's call "trimMemory", issue #524).
// On the iOS core, CloseIdle ends the TCP connections through the tunnel
// that carried nothing for longest, and leaves the others and the tunnel
// as they were. On the desktop core it ends nothing.
func TestCloseIdleEndsTheIdlestConnectionsThroughTheTunnel(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	tun, client := tunPair(t)
	s := clientStack(t, client)
	e := iosEngine(url)
	if closed, open := e.CloseIdle(0, 10); closed != 0 || open != 0 {
		t.Fatalf("with no tunnel: closed %d of %d", closed, open)
	}
	if c, ok := e.TCPCounts(); ok {
		t.Fatalf("with no tunnel: counts %+v", c)
	}
	if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
		t.Fatalf("Prepare: %v %+v", err, st)
	}
	if st, err := e.Attach(tun); err != nil || st.State != Connected {
		t.Fatalf("Attach: %v %+v", err, st)
	}
	defer e.Disconnect()

	// Four connections, each with one request answered, held open. The
	// first is used again later, so the second and third are the idlest.
	const probe = "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\n\r\n"
	var conns []net.Conn
	for range 4 {
		c := request(t, s, probe, 0)
		if c == nil {
			t.FailNow()
		}
		defer c.Close()
		conns = append(conns, c)
		time.Sleep(20 * time.Millisecond)
	}
	time.Sleep(200 * time.Millisecond)
	if !carries(conns[0]) {
		t.Fatal("the first connection does not carry another request")
	}

	closed, open := e.CloseIdle(100*time.Millisecond, 2)
	counts, counted := e.TCPCounts()
	if !wantIOSCore {
		if closed != 0 || open != 0 {
			t.Errorf("the desktop core closed %d of %d", closed, open)
		}
		if counted {
			t.Errorf("the desktop core counts its connections: %+v", counts)
		}
		for i, c := range conns {
			if !carries(c) {
				t.Errorf("the desktop core ended connection %d", i)
			}
		}
		return
	}
	if closed != 2 || open != 4 {
		t.Fatalf("CloseIdle closed %d of %d, want 2 of 4", closed, open)
	}
	if !counted || counts.Open != 2 || counts.Refused != 0 || counts.LimitClosed != 0 {
		t.Errorf("TCPCounts after CloseIdle: %+v %v, want 2 open and nothing refused or ended near the limit", counts, counted)
	}
	if !ended(conns[1]) || !ended(conns[2]) {
		t.Error("an idlest connection is still open")
	}
	if !carries(conns[0]) || !carries(conns[3]) {
		t.Error("a connection CloseIdle did not end no longer carries")
	}
	// The tunnel carries new connections as before.
	if got := fetch(t, s); !strings.Contains(got, "204") {
		t.Errorf("a new connection through the tunnel: %q", got)
	}
	// The connection of the fetch may still be ending.
	if closed, open := e.CloseIdle(time.Hour, 10); closed != 0 || open < 2 {
		t.Errorf("none idle an hour: closed %d of %d, want 0 of 2 or more", closed, open)
	}
}

// The iOS core's TUN inbound takes 224 TCP connections at once
// (ios/core/patches/xray-tun-tcp-memory.patch), and 224 open connections
// leave the core under the footprint at which the extension asks for a
// trim. Connections that apps keep open and idle would then hold every
// place until Xray's idle time of 300 seconds ends them. Near the limit,
// the inbound ends the connections idle 10 seconds or more by itself
// (ios/core/patches/xray-tun-trim-idle.patch), so a new connection opens
// a few seconds later, and one in use stays open (issue #524).
//
// It runs on the iOS core only and takes about 15 seconds.
func TestANewConnectionOpensWhenIdleOnesFillTheLimit(t *testing.T) {
	if !wantIOSCore {
		t.Skip("the limit is the iOS core's; the desktop core takes 65,535 connections at once")
	}
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	tun, client := tunPair(t)
	s := clientStack(t, client)
	e := iosEngine(url)
	if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
		t.Fatalf("Prepare: %v %+v", err, st)
	}
	if st, err := e.Attach(tun); err != nil || st.State != Connected {
		t.Fatalf("Attach: %v %+v", err, st)
	}
	defer e.Disconnect()

	// 224 connections, each with one request answered, held open.
	const limit = 224
	const probe = "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\n\r\n"
	var conns []net.Conn
	for range limit {
		c := request(t, s, probe, 0)
		if c == nil {
			t.FailNow()
		}
		defer c.Close()
		conns = append(conns, c)
	}
	held := time.Now()
	// The limit holds: one more is refused while none has been idle long,
	// and the inbound counts its SYNs.
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	if c, err := tryRequest(ctx, s, probe, 0); err == nil {
		c.Close()
		t.Fatalf("connection %d opened at once", limit+1)
	}
	cancel()
	if c, ok := e.TCPCounts(); !ok || c.Open != limit || c.Refused == 0 || c.LimitClosed != 0 {
		t.Errorf("TCPCounts at the limit: %+v %v, want %d open, SYNs refused and none ended", c, ok, limit)
	}

	// The first stays in use while the others go past 10 seconds idle.
	for time.Since(held) < 12*time.Second {
		if !carries(conns[0]) {
			t.Fatal("the connection in use stopped carrying")
		}
		time.Sleep(time.Second)
	}
	ctx, cancel = context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, err := tryRequest(ctx, s, probe, 0)
	if err != nil {
		t.Fatalf("a new connection with %d idle ones open: %v", limit, err)
	}
	c.Close()
	if !carries(conns[0]) {
		t.Error("the inbound ended the connection in use")
	}
	// Ended until fewer than 200 were open, and no more than to 176.
	left := len(closeEnded(conns))
	if left < 176 || left >= 200 {
		t.Errorf("%d of %d connections left open, want 176 to 199", left, limit)
	}
	if c, ok := e.TCPCounts(); !ok || c.LimitClosed != uint64(limit-left) {
		t.Errorf("TCPCounts after: %+v %v, want %d ended near the limit", c, ok, limit-left)
	}
}

// carries reports whether c answers one more request.
func carries(c net.Conn) bool {
	_ = c.SetDeadline(time.Now().Add(10 * time.Second))
	if _, err := c.Write([]byte("GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\n\r\n")); err != nil {
		return false
	}
	resp, err := http.ReadResponse(bufio.NewReader(c), nil)
	if err != nil {
		return false
	}
	resp.Body.Close()
	return resp.StatusCode == http.StatusNoContent
}

// ended reports whether c was closed from the tunnel's side: a read ends
// at once, with no answer.
func ended(c net.Conn) bool {
	_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
	n, err := c.Read(make([]byte, 1))
	if ne, ok := err.(net.Error); ok && ne.Timeout() {
		return false
	}
	return n == 0 && err != nil
}
