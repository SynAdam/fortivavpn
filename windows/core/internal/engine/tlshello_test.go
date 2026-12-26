package engine

// The TLS hello the core sends to a door. A VLESS link over TCP with TLS is
// read as a door's link is (link.Parse, Outbound), started in a core
// instance, and dialled through it to a local listener, which reads the
// hello and closes: the hello comes from the core's own uTLS. It is taken
// once with fingerprint "chrome", the one the binding tests use
// (internal/binding/features_test.go), and once with no fingerprint, which
// the core fills in itself.
//
// The test logs what it reads, for a person to compare across core
// versions: go test ./internal/engine -run TestTLSHello -v. It fails when
// the hello is no longer a browser's, or when a link without a fingerprint
// no longer sends the same hello as "chrome".

import (
	"context"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"slices"
	"strings"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// Extensions a browser's hello carries and Go's crypto/tls never sends.
const (
	extCompressCertificate  = 27
	extEncryptedClientHello = 0xfe0d
)

// extNames are the extensions a hello is likely to carry, by number.
var extNames = map[uint16]string{
	0: "server_name", 5: "status_request", 10: "supported_groups",
	11: "ec_point_formats", 13: "signature_algorithms", 16: "alpn",
	18: "signed_certificate_timestamp", 21: "padding",
	23: "extended_master_secret", 27: "compress_certificate",
	35: "session_ticket", 41: "pre_shared_key", 43: "supported_versions",
	45: "psk_key_exchange_modes", 50: "signature_algorithms_cert", 51: "key_share",
	0x4469: "application_settings (old)", 0x44cd: "application_settings",
	0xca34: "trust_anchors", 0xfe0d: "encrypted_client_hello",
	0xff01: "renegotiation_info",
}

// groupNames are the key exchange groups a hello is likely to offer, by
// number.
var groupNames = map[uint16]string{
	0x0017: "secp256r1", 0x0018: "secp384r1", 0x0019: "secp521r1",
	0x001d: "x25519", 0x11ec: "X25519MLKEM768", 0x6399: "X25519Kyber768Draft00",
}

// helloRecord is what the test reads of a ClientHello.
type helloRecord struct {
	ciphers    []uint16
	extensions []uint16 // in the order sent
	alpn       []string
	groups     []uint16 // supported_groups, in the order sent
	keyShares  []uint16 // the groups of key_share, in the order sent
}

// grease reports whether v is a GREASE value (RFC 8701), which a browser
// puts in at random among its cipher suites and extensions.
func grease(v uint16) bool { return v&0x0f0f == 0x0a0a && v>>8 == v&0xff }

// normal is values with every GREASE value as 0x0a0a, sorted.
func normal(values []uint16) []uint16 {
	out := make([]uint16, len(values))
	for i, v := range values {
		if grease(v) {
			v = 0x0a0a
		}
		out[i] = v
	}
	slices.Sort(out)
	return out
}

func (h helloRecord) String() string {
	var b strings.Builder
	ciphers := make([]string, len(h.ciphers))
	for i, c := range h.ciphers {
		switch name := tls.CipherSuiteName(c); {
		case grease(c):
			ciphers[i] = "GREASE"
		case strings.HasPrefix(name, "0x"):
			ciphers[i] = fmt.Sprintf("0x%04x", c)
		default:
			ciphers[i] = fmt.Sprintf("%s (0x%04x)", name, c)
		}
	}
	fmt.Fprintf(&b, "cipher suites (%d, in the order sent): %s\n", len(h.ciphers), strings.Join(ciphers, ", "))
	exts := make([]string, 0, len(h.extensions))
	for _, e := range normal(h.extensions) {
		name, ok := extNames[e]
		switch {
		case e == 0x0a0a:
			exts = append(exts, "GREASE")
		case ok:
			exts = append(exts, fmt.Sprintf("%s (%d)", name, e))
		default:
			exts = append(exts, fmt.Sprintf("%d", e))
		}
	}
	fmt.Fprintf(&b, "extensions (%d, by number; a Chrome hello sends them in a new order each time): %s\n", len(h.extensions), strings.Join(exts, ", "))
	fmt.Fprintf(&b, "supported groups: %s\n", groupList(h.groups))
	fmt.Fprintf(&b, "key shares: %s\n", groupList(h.keyShares))
	fmt.Fprintf(&b, "ALPN: %s", strings.Join(h.alpn, ", "))
	return b.String()
}

// groupList names each group of groups, in order.
func groupList(groups []uint16) string {
	names := make([]string, len(groups))
	for i, g := range groups {
		name, ok := groupNames[g]
		switch {
		case grease(g):
			names[i] = "GREASE"
		case ok:
			names[i] = fmt.Sprintf("%s (0x%04x)", name, g)
		default:
			names[i] = fmt.Sprintf("0x%04x", g)
		}
	}
	return strings.Join(names, ", ")
}

// readHello reads the first TLS record from r and returns the ClientHello
// in it.
func readHello(r io.Reader) (helloRecord, error) {
	var header [5]byte
	if _, err := io.ReadFull(r, header[:]); err != nil {
		return helloRecord{}, err
	}
	if header[0] != 22 {
		return helloRecord{}, fmt.Errorf("record type %d, not a handshake", header[0])
	}
	body := make([]byte, binary.BigEndian.Uint16(header[3:]))
	if _, err := io.ReadFull(r, body); err != nil {
		return helloRecord{}, err
	}
	if len(body) < 4 || body[0] != 1 {
		return helloRecord{}, errors.New("not a ClientHello")
	}
	size := int(body[1])<<16 | int(body[2])<<8 | int(body[3])
	if size > len(body)-4 {
		return helloRecord{}, errors.New("a ClientHello longer than its record")
	}
	return parseHello(body[4 : 4+size])
}

// parseHello reads a ClientHello's message body (RFC 8446, 4.1.2).
func parseHello(m []byte) (helloRecord, error) {
	var h helloRecord
	short := errors.New("a ClientHello cut short")
	// take returns the next n bytes of m.
	take := func(n int) ([]byte, bool) {
		if n > len(m) {
			return nil, false
		}
		out := m[:n]
		m = m[n:]
		return out, true
	}
	// vector returns the next vector of m, whose length takes size bytes.
	vector := func(size int) ([]byte, bool) {
		l, ok := take(size)
		if !ok {
			return nil, false
		}
		n := 0
		for _, b := range l {
			n = n<<8 | int(b)
		}
		return take(n)
	}
	if _, ok := take(2 + 32); !ok { // version, random
		return h, short
	}
	if _, ok := vector(1); !ok { // session id
		return h, short
	}
	ciphers, ok := vector(2)
	if !ok || len(ciphers)%2 != 0 {
		return h, short
	}
	for i := 0; i < len(ciphers); i += 2 {
		h.ciphers = append(h.ciphers, binary.BigEndian.Uint16(ciphers[i:]))
	}
	if _, ok := vector(1); !ok { // compression methods
		return h, short
	}
	exts, ok := vector(2)
	if !ok {
		return h, short
	}
	for len(exts) > 0 {
		if len(exts) < 4 {
			return h, short
		}
		kind, n := binary.BigEndian.Uint16(exts), int(binary.BigEndian.Uint16(exts[2:]))
		if 4+n > len(exts) {
			return h, short
		}
		data := exts[4 : 4+n]
		exts = exts[4+n:]
		h.extensions = append(h.extensions, kind)
		if len(data) < 2 {
			continue
		}
		switch kind {
		case 16: // alpn: names, each after its length in one byte
			for list := data[2:]; len(list) > 0; {
				l := int(list[0])
				if 1+l > len(list) {
					return h, short
				}
				h.alpn = append(h.alpn, string(list[1:1+l]))
				list = list[1+l:]
			}
		case 10: // supported_groups: two bytes each
			for list := data[2:]; len(list) >= 2; list = list[2:] {
				h.groups = append(h.groups, binary.BigEndian.Uint16(list))
			}
		case 51: // key_share: each a group, then its key after its length in two bytes
			for list := data[2:]; len(list) >= 4; {
				l := int(binary.BigEndian.Uint16(list[2:]))
				if 4+l > len(list) {
					return h, short
				}
				h.keyShares = append(h.keyShares, binary.BigEndian.Uint16(list))
				list = list[4+l:]
			}
		}
	}
	return h, nil
}

// helloThroughCore dials a local listener through a core started with a
// VLESS link over TCP with TLS and fingerprint fp, none when empty, and
// returns the hello the listener read.
func helloThroughCore(t *testing.T, fp string) helloRecord {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	got := make(chan helloRecord, 1)
	failed := make(chan error, 1)
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			failed <- err
			return
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
		h, err := readHello(conn)
		if err != nil {
			failed <- err
			return
		}
		got <- h
	}()

	raw := fmt.Sprintf("vless://%s@%s?type=tcp&security=tls&sni=cdn.example.net&encryption=none", testUUID, ln.Addr())
	if fp != "" {
		raw += "&fp=" + fp
	}
	l, err := link.Parse(raw + "#hello")
	if err != nil {
		t.Fatal(err)
	}
	out, err := l.Outbound("proxy")
	if err != nil {
		t.Fatal(err)
	}
	inst, err := startInstance(&xray.Config{Outbounds: []xray.Outbound{*out}})
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	// The address inside the tunnel is never dialled: the hello is all the
	// listener reads.
	conn, err := core.Dial(ctx, inst, xnet.TCPDestination(xnet.ParseAddress("192.0.2.80"), 80))
	if err == nil {
		defer conn.Close()
		go func() { _, _ = conn.Write([]byte("GET / HTTP/1.1\r\nHost: example.net\r\n\r\n")) }()
	}
	select {
	case h := <-got:
		return h
	case err := <-failed:
		t.Fatalf("fingerprint %q: the listener read no hello: %v", fp, err)
	case <-ctx.Done():
		t.Fatalf("fingerprint %q: no hello reached the listener", fp)
	}
	return helloRecord{}
}

func TestTLSHelloThroughTheCore(t *testing.T) {
	chrome := helloThroughCore(t, "chrome")
	none := helloThroughCore(t, "")
	for _, c := range []struct {
		name  string
		hello helloRecord
	}{{`fingerprint "chrome"`, chrome}, {"no fingerprint", none}} {
		t.Logf("%s:\n%s", c.name, c.hello)
		// A browser's hello, not Go's: GREASE among the cipher suites and
		// the extensions, and extensions crypto/tls never sends.
		if !slices.ContainsFunc(c.hello.ciphers, grease) {
			t.Errorf("%s: no GREASE cipher suite", c.name)
		}
		if !slices.ContainsFunc(c.hello.extensions, grease) {
			t.Errorf("%s: no GREASE extension", c.name)
		}
		for _, e := range []uint16{extCompressCertificate, extEncryptedClientHello} {
			if !slices.Contains(c.hello.extensions, e) {
				t.Errorf("%s: no %s extension", c.name, extNames[e])
			}
		}
		if len(c.hello.alpn) == 0 {
			t.Errorf("%s: no ALPN", c.name)
		}
	}
	// A link without a fingerprint gets the same hello as "chrome".
	if !slices.Equal(normal(chrome.ciphers), normal(none.ciphers)) ||
		!slices.Equal(normal(chrome.extensions), normal(none.extensions)) ||
		!slices.Equal(normal(chrome.groups), normal(none.groups)) ||
		!slices.Equal(normal(chrome.keyShares), normal(none.keyShares)) ||
		!slices.Equal(chrome.alpn, none.alpn) {
		t.Errorf("a link without a fingerprint sends another hello than \"chrome\"")
	}
}
