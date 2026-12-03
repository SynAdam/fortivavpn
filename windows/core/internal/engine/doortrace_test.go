package engine

import (
	"errors"
	"strings"
	"testing"
)

// record is one TLS record header with a body of n bytes.
func record(kind byte, n int) []byte {
	out := []byte{kind, 3, 3, byte(n >> 8), byte(n)}
	return append(out, make([]byte, n)...)
}

func joined(parts ...[]byte) []byte {
	var out []byte
	for _, p := range parts {
		out = append(out, p...)
	}
	return out
}

// What a client writes, in TLS 1.3 and 1.2, split in every way, reads as a
// hello and then a done handshake at the first application data record.
func TestTheRecordWatchFindsTheHandshake(t *testing.T) {
	tls13 := joined(record(recordHandshake, 517), record(recordChangeCipherSpec, 1), record(recordApplicationData, 53), record(recordApplicationData, 100))
	tls12 := joined(record(recordHandshake, 300), record(recordHandshake, 70), record(recordChangeCipherSpec, 1), record(recordHandshake, 40), record(recordApplicationData, 100))
	// The app's split sends the hello as several records.
	split := joined(record(recordHandshake, 15), record(recordHandshake, 12), record(recordHandshake, 490), record(recordChangeCipherSpec, 1), record(recordApplicationData, 53))

	for name, stream := range map[string][]byte{"tls13": tls13, "tls12": tls12, "split": split} {
		appAt := -1
		for i := len(stream) - 1; i >= 0; i-- {
			if stream[i] == recordApplicationData && i+4 < len(stream) && stream[i+1] == 3 {
				appAt = i
			}
		}
		for _, size := range []int{len(stream), 1, 2, 3, 5, 7, 64, 517} {
			var w recordWatch
			sawHello, sawApp, at := false, false, -1
			for off := 0; off < len(stream); off += size {
				end := min(off+size, len(stream))
				hello, app := w.feed(stream[off:end])
				if hello {
					if sawHello {
						t.Errorf("%s in pieces of %d: hello twice", name, size)
					}
					sawHello = true
				}
				if app && !sawApp {
					sawApp, at = true, end
				}
			}
			if !sawHello || !sawApp {
				t.Errorf("%s in pieces of %d: hello %v, done %v", name, size, sawHello, sawApp)
			}
			if at <= appAt || at > appAt+size+5 {
				t.Errorf("%s in pieces of %d: done after byte %d, the record starts at %d", name, size, at, appAt)
			}
		}
	}
}

// A connection that does not start with a TLS handshake is not TLS, and
// application data before any hello is not a handshake.
func TestTheRecordWatchLeavesOtherBytesAlone(t *testing.T) {
	for name, stream := range map[string][]byte{
		"vless":    {0, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66},
		"http":     []byte("GET /ws HTTP/1.1\r\nHost: door.example.net\r\n\r\n"),
		"app-only": record(recordApplicationData, 20),
		"sslv2ish": {0x80, 0x2e, 0x01, 0x03, 0x01, 0, 0},
	} {
		var w recordWatch
		hello, app := w.feed(stream)
		more, moreApp := w.feed(record(recordApplicationData, 8))
		if hello || app || more || moreApp {
			t.Errorf("%s: hello %v, done %v", name, hello || more, app || moreApp)
		}
	}
}

// Every IPv4 and IPv6 address in a check's error is cut out; the rest,
// ports included, stays.
func TestCheckErrorsCarryNoAddress(t *testing.T) {
	for in, want := range map[string]string{
		"dial tcp 192.0.2.1:443: connect: connection refused":                                  "dial tcp <ip>:443: connect: connection refused",
		"read tcp 192.0.2.10:51000->198.51.100.2:443: read: connection reset by peer":          "read tcp <ip>:51000-><ip>:443: read: connection reset by peer",
		"dial tcp [2001:db8::1]:443: connect: network is unreachable":                          "dial tcp [<ip>]:443: connect: network is unreachable",
		"write tcp [2001:db8:1::5%en0]:51000->[2001:db8::2]:443: write: broken pipe":           "write tcp [<ip>]:51000->[<ip>]:443: write: broken pipe",
		"lookup door.example.net on 203.0.113.53:53: no such host":                             "lookup door.example.net on <ip>:53: no such host",
		"proxy/vless/outbound: failed to find an available destination > 203.0.113.7: timeout": "proxy/vless/outbound: failed to find an available destination > <ip>: timeout",
		"tls: handshake failure":                  "tls: handshake failure",
		"probe answered HTTP 503":                 "probe answered HTTP 503",
		"Xray 26.7.28 at 12:30:45, version 1.2.3": "Xray 26.7.28 at 12:30:45, version 1.2.3",
		"no answer in 3000 ms":                    "no answer in 3000 ms",
	} {
		if got := cutAddresses(in); got != want {
			t.Errorf("%q:\n got %q\nwant %q", in, got, want)
		}
	}
	long := "some cause > another cause > read tcp 192.0.2.10:51000->198.51.100.2:443: read: connection reset by peer and a long tail of words after it"
	if got := shorten(errors.New(long)); len(got) > maxPingError || strings.Contains(got, "192.0.2.10") || strings.Contains(got, "198.51.100.2") {
		t.Errorf("shorten: %q", got)
	}
}
