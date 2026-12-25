// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Package localproxy is the terminal build's proxy port: SOCKS5 and HTTP on
// one port of the loopback address, for the programs a person runs in a
// terminal. Every connection it takes goes out through Dial, which is the
// tunnel. A client must give the user name and the password of the run,
// which is made new each time the program starts, so another person's
// program on the same computer cannot use the port.
//
// SOCKS5 takes CONNECT only, with user name and password (RFC 1928, RFC
// 1929). HTTP takes CONNECT, and plain requests with an absolute http URL,
// with Basic in Proxy-Authorization. Nothing is logged about where a
// connection goes.
package localproxy

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

// DefaultUser is the user name of the port. The password is what keeps
// other programs out.
const DefaultUser = "fortiva"

// ErrNoTunnel is what Dial returns when no tunnel is up. The port answers
// it as "not connected" rather than as a failed connection.
var ErrNoTunnel = errors.New("no tunnel is up")

// Server serves the port.
type Server struct {
	// Dial opens a connection through the tunnel.
	Dial func(ctx context.Context, network, addr string) (net.Conn, error)
	// User and Password are what a client must give.
	User, Password string
	Logf           func(format string, args ...any)
	// HandshakeTimeout bounds the time from a new connection to its first
	// relayed byte, and IdleTimeout the wait for the next request on a kept
	// HTTP connection. Defaults: 30 seconds and 2 minutes.
	HandshakeTimeout time.Duration
	IdleTimeout      time.Duration

	once      sync.Once
	transport *http.Transport
	conns     sync.WaitGroup
}

// NewPassword makes a password for one run: 18 random bytes, as 24
// characters that need no escaping in a URL.
func NewPassword() (string, error) {
	var b [18]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b[:]), nil
}

// Loopback refuses an address the port would be reachable on from another
// computer. Only the loopback address and "localhost" pass.
func Loopback(addr string) error {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return err
	}
	if host == "localhost" {
		return nil
	}
	if ip := net.ParseIP(host); ip != nil && ip.IsLoopback() {
		return nil
	}
	return fmt.Errorf("%s is not a loopback address: the proxy port listens only on this computer", host)
}

// Serve takes connections on l until ctx ends, then closes them all.
func (s *Server) Serve(ctx context.Context, l net.Listener) error {
	stop := context.AfterFunc(ctx, func() { _ = l.Close() })
	defer stop()
	defer s.conns.Wait()
	for {
		c, err := l.Accept()
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return nil
			}
			return err
		}
		s.conns.Add(1)
		go func() {
			defer s.conns.Done()
			s.serveConn(ctx, c)
		}()
	}
}

func (s *Server) serveConn(ctx context.Context, c net.Conn) {
	defer c.Close()
	stop := context.AfterFunc(ctx, func() { _ = c.Close() })
	defer stop()
	_ = c.SetDeadline(time.Now().Add(s.handshakeTimeout()))
	br := bufio.NewReader(c)
	first, err := br.Peek(1)
	if err != nil {
		return
	}
	if first[0] == socksVersion {
		s.socks(ctx, c, br)
		return
	}
	s.http(ctx, c, br)
}

func (s *Server) handshakeTimeout() time.Duration {
	if s.HandshakeTimeout > 0 {
		return s.HandshakeTimeout
	}
	return 30 * time.Second
}

func (s *Server) idleTimeout() time.Duration {
	if s.IdleTimeout > 0 {
		return s.IdleTimeout
	}
	return 2 * time.Minute
}

func (s *Server) logf(format string, args ...any) {
	if s.Logf != nil {
		s.Logf(format, args...)
	}
}

// allowed compares in constant time, so how long it takes says nothing
// about the password.
func (s *Server) allowed(user, password string) bool {
	u := subtle.ConstantTimeCompare([]byte(user), []byte(s.User))
	p := subtle.ConstantTimeCompare([]byte(password), []byte(s.Password))
	return s.Password != "" && u&p == 1
}

// ── SOCKS5 ───────────────────────────────────────────────────────────────

const (
	socksVersion  = 0x05
	authVersion   = 0x01
	methodUserPwd = 0x02
	methodNone    = 0xFF
	cmdConnect    = 0x01

	atypIPv4   = 0x01
	atypDomain = 0x03
	atypIPv6   = 0x04

	replyOK             = 0x00
	replyFailure        = 0x01
	replyNetUnreachable = 0x03
	replyHostUnreach    = 0x04
	replyCmdUnsupported = 0x07
	replyAtypUnsupport  = 0x08
)

func (s *Server) socks(ctx context.Context, c net.Conn, br *bufio.Reader) {
	var head [2]byte
	if _, err := io.ReadFull(br, head[:]); err != nil {
		return
	}
	methods := make([]byte, head[1])
	if _, err := io.ReadFull(br, methods); err != nil {
		return
	}
	if !bytes.Contains(methods, []byte{methodUserPwd}) {
		// No password offered: the port takes none without one.
		_, _ = c.Write([]byte{socksVersion, methodNone})
		return
	}
	if _, err := c.Write([]byte{socksVersion, methodUserPwd}); err != nil {
		return
	}
	if v, err := br.ReadByte(); err != nil || v != authVersion {
		return
	}
	user, err := readField(br)
	if err != nil {
		return
	}
	password, err := readField(br)
	if err != nil {
		return
	}
	if !s.allowed(user, password) {
		_, _ = c.Write([]byte{authVersion, 0x01})
		s.logf("[proxy] a SOCKS client gave a wrong user name or password")
		return
	}
	if _, err := c.Write([]byte{authVersion, 0x00}); err != nil {
		return
	}

	var req [4]byte
	if _, err := io.ReadFull(br, req[:]); err != nil || req[0] != socksVersion {
		return
	}
	addr, err := readAddr(br, req[3])
	if err != nil {
		socksReply(c, replyAtypUnsupport)
		return
	}
	if req[1] != cmdConnect {
		// BIND and UDP ASSOCIATE: the tunnel carries TCP from this port.
		socksReply(c, replyCmdUnsupported)
		return
	}
	up, err := s.Dial(ctx, "tcp", addr)
	if err != nil {
		switch {
		case errors.Is(err, ErrNoTunnel):
			socksReply(c, replyNetUnreachable)
		case ctx.Err() != nil:
			socksReply(c, replyFailure)
		default:
			socksReply(c, replyHostUnreach)
		}
		return
	}
	defer up.Close()
	socksReply(c, replyOK)
	_ = c.SetDeadline(time.Time{})
	relay(c, up, br)
}

func readField(br *bufio.Reader) (string, error) {
	n, err := br.ReadByte()
	if err != nil {
		return "", err
	}
	b := make([]byte, n)
	if _, err := io.ReadFull(br, b); err != nil {
		return "", err
	}
	return string(b), nil
}

func readAddr(br *bufio.Reader, atyp byte) (string, error) {
	var host string
	switch atyp {
	case atypIPv4, atypIPv6:
		size := net.IPv4len
		if atyp == atypIPv6 {
			size = net.IPv6len
		}
		ip := make(net.IP, size)
		if _, err := io.ReadFull(br, ip); err != nil {
			return "", err
		}
		host = ip.String()
	case atypDomain:
		name, err := readField(br)
		if err != nil {
			return "", err
		}
		if name == "" {
			return "", errors.New("empty name")
		}
		host = name
	default:
		return "", fmt.Errorf("address type %d", atyp)
	}
	var port [2]byte
	if _, err := io.ReadFull(br, port[:]); err != nil {
		return "", err
	}
	return net.JoinHostPort(host, strconv.Itoa(int(binary.BigEndian.Uint16(port[:])))), nil
}

// socksReply answers a request, with an empty bound address: the client
// never needs it for CONNECT.
func socksReply(c net.Conn, code byte) {
	_, _ = c.Write([]byte{socksVersion, code, 0x00, atypIPv4, 0, 0, 0, 0, 0, 0})
}

// ── HTTP ─────────────────────────────────────────────────────────────────

// hopHeaders are the headers that belong to one connection (RFC 9110,
// section 7.6.1), and the proxy's own.
var hopHeaders = []string{
	"Connection", "Keep-Alive", "Proxy-Authenticate", "Proxy-Authorization",
	"Proxy-Connection", "Te", "Trailer", "Transfer-Encoding", "Upgrade",
}

func (s *Server) http(ctx context.Context, c net.Conn, br *bufio.Reader) {
	for {
		req, err := http.ReadRequest(br)
		if err != nil {
			return
		}
		if !s.authorized(req.Header.Get("Proxy-Authorization")) {
			s.logf("[proxy] an HTTP client gave no password or a wrong one")
			answer(c, http.StatusProxyAuthRequired, "This port needs the user name and password that \"fortiva-terminal env\" prints.\n",
				http.Header{"Proxy-Authenticate": {`Basic realm="Fortiva"`}})
			return
		}
		if req.Method == http.MethodConnect {
			s.connect(ctx, c, br, req)
			return
		}
		if req.URL.Scheme != "http" || req.URL.Host == "" {
			answer(c, http.StatusBadRequest, "This port is a proxy: send CONNECT, or a request with a full http:// URL.\n", nil)
			return
		}
		_ = c.SetDeadline(time.Time{})
		if !s.forward(ctx, c, req) {
			return
		}
		_ = c.SetReadDeadline(time.Now().Add(s.idleTimeout()))
	}
}

func (s *Server) authorized(header string) bool {
	encoded, ok := strings.CutPrefix(header, "Basic ")
	if !ok {
		return false
	}
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(encoded))
	if err != nil {
		return false
	}
	user, password, ok := strings.Cut(string(raw), ":")
	return ok && s.allowed(user, password)
}

func (s *Server) connect(ctx context.Context, c net.Conn, br *bufio.Reader, req *http.Request) {
	addr := req.Host
	if _, _, err := net.SplitHostPort(addr); err != nil {
		addr = net.JoinHostPort(strings.Trim(addr, "[]"), "443")
	}
	up, err := s.Dial(ctx, "tcp", addr)
	if err != nil {
		dialFailed(c, err)
		return
	}
	defer up.Close()
	if _, err := io.WriteString(c, "HTTP/1.1 200 Connection established\r\n\r\n"); err != nil {
		return
	}
	_ = c.SetDeadline(time.Time{})
	relay(c, up, br)
}

// forward sends one plain request through the tunnel and writes its answer.
// It reports whether the connection can take another request.
func (s *Server) forward(ctx context.Context, c net.Conn, req *http.Request) bool {
	keep := !req.Close
	out := req.Clone(ctx)
	out.RequestURI = ""
	for _, h := range hopHeaders {
		out.Header.Del(h)
	}
	resp, err := s.roundTripper().RoundTrip(out)
	if err != nil {
		dialFailed(c, err)
		return false
	}
	defer resp.Body.Close()
	for _, h := range hopHeaders {
		resp.Header.Del(h)
	}
	// An answer with no length and no chunks ends where the connection
	// ends, so the client's connection closes after it. resp.Write marks
	// such an answer "Connection: close", a HEAD answer too.
	if resp.ContentLength < 0 && !chunked(resp.TransferEncoding) {
		keep = false
	}
	resp.Close = !keep
	if err := resp.Write(c); err != nil {
		return false
	}
	return keep
}

func chunked(te []string) bool {
	return len(te) > 0 && te[0] == "chunked"
}

func (s *Server) roundTripper() *http.Transport {
	s.once.Do(func() {
		s.transport = &http.Transport{
			Proxy:       nil,
			DialContext: s.Dial,
			// The answer goes back as the site sent it.
			DisableCompression:    true,
			MaxIdleConns:          16,
			IdleConnTimeout:       time.Minute,
			ResponseHeaderTimeout: 2 * time.Minute,
		}
	})
	return s.transport
}

func dialFailed(c net.Conn, err error) {
	if errors.Is(err, ErrNoTunnel) {
		answer(c, http.StatusServiceUnavailable, "Fortiva is not connected. Run \"fortiva-terminal status\" to see why.\n", nil)
		return
	}
	answer(c, http.StatusBadGateway, "The site could not be reached through Fortiva.\n", nil)
}

func answer(c net.Conn, status int, text string, header http.Header) {
	if header == nil {
		header = http.Header{}
	}
	header.Set("Content-Type", "text/plain; charset=utf-8")
	resp := &http.Response{
		StatusCode:    status,
		ProtoMajor:    1,
		ProtoMinor:    1,
		Header:        header,
		Body:          io.NopCloser(strings.NewReader(text)),
		ContentLength: int64(len(text)),
		Close:         true,
	}
	_ = resp.Write(c)
}

// ── both ─────────────────────────────────────────────────────────────────

// relay copies both ways until either side ends, then closes both. What
// the client sent past its request, still in br, goes first.
func relay(client net.Conn, up net.Conn, br *bufio.Reader) {
	if n := br.Buffered(); n > 0 {
		head, _ := br.Peek(n)
		if _, err := up.Write(head); err != nil {
			return
		}
		_, _ = br.Discard(n)
	}
	done := make(chan struct{}, 2)
	go func() {
		_, _ = io.Copy(up, client)
		done <- struct{}{}
	}()
	go func() {
		_, _ = io.Copy(client, up)
		done <- struct{}{}
	}()
	<-done
	_ = client.Close()
	_ = up.Close()
	<-done
}
