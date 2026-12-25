package localproxy

import (
	"bufio"
	"context"
	"encoding/base64"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	xproxy "golang.org/x/net/proxy"
)

const testPassword = "c2VjcmV0LWZvci10aGUtdGVzdA"

// running starts a port whose Dial goes straight to the address asked, and
// counts the dials. down makes Dial answer as with no tunnel up.
func running(t *testing.T, down bool) (addr string, dials *atomic.Int32) {
	t.Helper()
	dials = new(atomic.Int32)
	s := &Server{
		User: DefaultUser, Password: testPassword, Logf: t.Logf,
		Dial: func(ctx context.Context, network, addr string) (net.Conn, error) {
			dials.Add(1)
			if down {
				return nil, ErrNoTunnel
			}
			var d net.Dialer
			return d.DialContext(ctx, network, addr)
		},
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = s.Serve(ctx, l); close(done) }()
	t.Cleanup(func() { cancel(); <-done })
	return l.Addr().String(), dials
}

// site answers every request with its path.
func site(t *testing.T) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Proxy-Authorization") != "" {
			t.Errorf("the site was sent the port's password")
		}
		_, _ = io.WriteString(w, "page "+r.URL.Path)
	}))
	t.Cleanup(srv.Close)
	return srv
}

func get(t *testing.T, client *http.Client, target string) string {
	t.Helper()
	resp, err := client.Get(target)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("%s answered %d: %s", target, resp.StatusCode, body)
	}
	return string(body)
}

func TestASocksClientWithThePasswordReachesTheSite(t *testing.T) {
	addr, dials := running(t, false)
	srv := site(t)
	dialer, err := xproxy.SOCKS5("tcp", addr, &xproxy.Auth{User: DefaultUser, Password: testPassword}, xproxy.Direct)
	if err != nil {
		t.Fatal(err)
	}
	client := &http.Client{Transport: &http.Transport{
		DialContext: dialer.(xproxy.ContextDialer).DialContext,
	}}
	if got := get(t, client, srv.URL+"/a"); got != "page /a" {
		t.Fatalf("answer %q", got)
	}
	if dials.Load() != 1 {
		t.Fatalf("%d dials", dials.Load())
	}
}

func TestASocksClientWithoutTheRightPasswordGetsNothing(t *testing.T) {
	addr, dials := running(t, false)
	srv := site(t)

	// No password offered at all.
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_, _ = c.Write([]byte{5, 1, 0})
	var got [2]byte
	if _, err := io.ReadFull(c, got[:]); err != nil || got != [2]byte{5, 0xFF} {
		t.Fatalf("answer %v (%v), want 5 255: no method taken", got, err)
	}

	// A wrong password.
	dialer, _ := xproxy.SOCKS5("tcp", addr, &xproxy.Auth{User: DefaultUser, Password: "wrong"}, xproxy.Direct)
	if _, err := dialer.Dial("tcp", strings.TrimPrefix(srv.URL, "http://")); err == nil {
		t.Fatal("a wrong password was taken")
	}
	if dials.Load() != 0 {
		t.Fatalf("%d dials without the password", dials.Load())
	}
}

// socksTo goes through the handshake with the password and sends a request
// with cmd for a host name, and returns the reply code.
func socksTo(t *testing.T, addr string, cmd byte) byte {
	t.Helper()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(10 * time.Second))
	_, _ = c.Write([]byte{5, 1, 2})
	r := bufio.NewReader(c)
	var head [2]byte
	_, _ = io.ReadFull(r, head[:])
	auth := []byte{1, byte(len(DefaultUser))}
	auth = append(auth, DefaultUser...)
	auth = append(auth, byte(len(testPassword)))
	auth = append(auth, testPassword...)
	_, _ = c.Write(auth)
	_, _ = io.ReadFull(r, head[:])
	if head != [2]byte{1, 0} {
		t.Fatalf("the password was refused: %v", head)
	}
	name := "h.example"
	req := []byte{5, cmd, 0, 3, byte(len(name))}
	req = append(req, name...)
	req = append(req, 0, 80)
	_, _ = c.Write(req)
	var reply [10]byte
	if _, err := io.ReadFull(r, reply[:]); err != nil {
		t.Fatal(err)
	}
	return reply[1]
}

func TestSocksTakesOnlyConnect(t *testing.T) {
	addr, dials := running(t, false)
	if code := socksTo(t, addr, 3); code != replyCmdUnsupported {
		t.Fatalf("UDP ASSOCIATE answered %d, want %d", code, replyCmdUnsupported)
	}
	if dials.Load() != 0 {
		t.Fatal("UDP ASSOCIATE dialled")
	}
}

func TestWithNoTunnelUpTheClientIsToldSo(t *testing.T) {
	addr, _ := running(t, true)
	if code := socksTo(t, addr, cmdConnect); code != replyNetUnreachable {
		t.Fatalf("SOCKS answered %d, want %d (network unreachable)", code, replyNetUnreachable)
	}
	proxyURL := &url.URL{Scheme: "http", User: url.UserPassword(DefaultUser, testPassword), Host: addr}
	client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)}}
	resp, err := client.Get("http://h.example/")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("HTTP answered %d, want 503", resp.StatusCode)
	}
}

func TestAnHTTPClientWithThePasswordReachesTheSiteAndKeepsItsConnection(t *testing.T) {
	addr, dials := running(t, false)
	srv := site(t)
	proxyURL := &url.URL{Scheme: "http", User: url.UserPassword(DefaultUser, testPassword), Host: addr}
	client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)}}
	for _, p := range []string{"/one", "/two"} {
		if got := get(t, client, srv.URL+p); got != "page "+p {
			t.Fatalf("answer %q", got)
		}
	}
	// Both requests went over the port's one connection to the site.
	if dials.Load() != 1 {
		t.Fatalf("%d dials for two requests", dials.Load())
	}
}

func TestHTTPConnectCarriesWhatTheClientSends(t *testing.T) {
	addr, _ := running(t, false)
	echo, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		c, err := echo.Accept()
		if err == nil {
			_, _ = io.Copy(c, c)
			c.Close()
		}
	}()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(10 * time.Second))
	token := base64.StdEncoding.EncodeToString([]byte(DefaultUser + ":" + testPassword))
	// The first bytes for the site come in the same write as the request.
	_, _ = io.WriteString(c, "CONNECT "+echo.Addr().String()+" HTTP/1.1\r\nHost: "+echo.Addr().String()+
		"\r\nProxy-Authorization: Basic "+token+"\r\n\r\nhello")
	r := bufio.NewReader(c)
	resp, err := http.ReadResponse(r, nil)
	if err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("CONNECT answered %v (%v)", resp, err)
	}
	got := make([]byte, 5)
	if _, err := io.ReadFull(r, got); err != nil || string(got) != "hello" {
		t.Fatalf("read %q (%v)", got, err)
	}
}

func TestAnHTTPClientWithoutThePasswordIsAskedForIt(t *testing.T) {
	addr, dials := running(t, false)
	srv := site(t)
	for name, user := range map[string]*url.Userinfo{
		"none":  nil,
		"wrong": url.UserPassword(DefaultUser, "wrong"),
	} {
		proxyURL := &url.URL{Scheme: "http", User: user, Host: addr}
		client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)}}
		resp, err := client.Get(srv.URL + "/x")
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusProxyAuthRequired || resp.Header.Get("Proxy-Authenticate") == "" {
			t.Fatalf("%s: answered %d", name, resp.StatusCode)
		}
	}
	if dials.Load() != 0 {
		t.Fatalf("%d dials without the password", dials.Load())
	}
}

func TestThePortListensOnlyOnThisComputer(t *testing.T) {
	for _, ok := range []string{"127.0.0.1:10808", "[::1]:10808", "localhost:10808"} {
		if err := Loopback(ok); err != nil {
			t.Errorf("%s refused: %v", ok, err)
		}
	}
	for _, bad := range []string{"0.0.0.0:10808", ":10808", "192.0.2.10:10808", "[2001:db8::1]:10808", "h.example:10808"} {
		if err := Loopback(bad); err == nil {
			t.Errorf("%s taken", bad)
		}
	}
}

func TestEachPasswordIsNew(t *testing.T) {
	a, _ := NewPassword()
	b, _ := NewPassword()
	if len(a) != 24 || a == b || url.QueryEscape(a) != a {
		t.Fatalf("passwords %q and %q", a, b)
	}
}

func TestServeEndsItsConnectionsWhenItStops(t *testing.T) {
	s := &Server{User: DefaultUser, Password: testPassword, Dial: func(ctx context.Context, network, addr string) (net.Conn, error) {
		var d net.Dialer
		return d.DialContext(ctx, network, addr)
	}}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = s.Serve(ctx, l); close(done) }()
	c, err := net.Dial("tcp", l.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_, _ = c.Write([]byte{5})
	time.Sleep(50 * time.Millisecond)
	cancel()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("Serve did not end")
	}
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	if _, err := c.Read(make([]byte, 1)); err == nil {
		t.Fatal("the connection stayed open")
	}
}

// closingSite answers one request with head and body, and no length, so the
// end of the body is where it closes the connection.
func closingSite(t *testing.T, head string) string {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				if _, err := http.ReadRequest(bufio.NewReader(c)); err != nil {
					return
				}
				_, _ = io.WriteString(c, head+"\r\n\r\nhello until close")
			}()
		}
	}()
	return l.Addr().String()
}

func TestAnAnswerWithNoLengthEndsTheClientConnection(t *testing.T) {
	addr, _ := running(t, false)
	token := base64.StdEncoding.EncodeToString([]byte(DefaultUser + ":" + testPassword))
	for name, head := range map[string]string{
		"HTTP/1.1": "HTTP/1.1 200 OK\r\nConnection: close",
		"HTTP/1.0": "HTTP/1.0 200 OK",
	} {
		host := closingSite(t, head)
		c, err := net.Dial("tcp", addr)
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		_, _ = io.WriteString(c, "GET http://"+host+"/x HTTP/1.1\r\nHost: "+host+
			"\r\nProxy-Authorization: Basic "+token+"\r\nProxy-Connection: Keep-Alive\r\n\r\n")
		r := bufio.NewReader(c)
		resp, err := http.ReadResponse(r, nil)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		// The client reads to the end, as curl does with an answer that has
		// no length. The port must close, or the read waits.
		body, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatalf("%s: the body did not end: %v (read %q)", name, err, body)
		}
		if string(body) != "hello until close" {
			t.Fatalf("%s: body %q", name, body)
		}
		if _, err := r.ReadByte(); err != io.EOF {
			t.Fatalf("%s: the connection stayed open (%v)", name, err)
		}
	}
}

func TestAChunkedAnswerKeepsTheClientConnection(t *testing.T) {
	addr, dials := running(t, false)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, "part one, ")
		w.(http.Flusher).Flush()
		_, _ = io.WriteString(w, "part two")
	}))
	t.Cleanup(srv.Close)
	proxyURL := &url.URL{Scheme: "http", User: url.UserPassword(DefaultUser, testPassword), Host: addr}
	var conns atomic.Int32
	client := &http.Client{Transport: &http.Transport{
		Proxy: http.ProxyURL(proxyURL),
		DialContext: func(ctx context.Context, network, a string) (net.Conn, error) {
			conns.Add(1)
			var d net.Dialer
			return d.DialContext(ctx, network, a)
		},
	}}
	for range 2 {
		if got := get(t, client, srv.URL+"/c"); got != "part one, part two" {
			t.Fatalf("answer %q", got)
		}
	}
	if conns.Load() != 1 || dials.Load() != 1 {
		t.Fatalf("%d client connections and %d dials for two chunked answers", conns.Load(), dials.Load())
	}
}
