package engine

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"math/big"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	confserial "github.com/xtls/xray-core/infra/conf/serial"
)

// Door checks with the arguments the app sends besides the link: the
// backend's outbound, the app's split and the wait (engine.Check).

// deadLink is a link to a port where nothing listens.
func deadLink(t *testing.T) string {
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#dead", testUUID, freePort(t))
}

// editEntry returns entry with change applied to its decoded JSON.
func editEntry(t *testing.T, entry string, change func(e map[string]any)) string {
	t.Helper()
	var e map[string]any
	if err := json.Unmarshal([]byte(entry), &e); err != nil {
		t.Fatal(err)
	}
	change(e)
	raw, err := json.Marshal(e)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func outboundOf(e map[string]any) map[string]any { return e["outbound"].(map[string]any) }

func TestWaitIsHeldAsOnAndroid(t *testing.T) {
	ms := func(v int64) *int64 { return &v }
	cases := []struct {
		in   *int64
		want time.Duration
	}{
		{nil, 3 * time.Second},
		{ms(8000), 8 * time.Second},
		{ms(1000), time.Second},
		{ms(50), time.Second},
		{ms(0), time.Second},
		{ms(-5), time.Second},
		{ms(20_000), 20 * time.Second},
		{ms(60_000), 20 * time.Second},
		{ms(1 << 62), 20 * time.Second},
		{ms(-1 << 62), time.Second},
	}
	for _, c := range cases {
		if got := (Check{TimeoutMs: c.in}).wait(); got != c.want {
			t.Errorf("timeoutMs %v: %v, want %v", c.in, got, c.want)
		}
	}
}

// The backend's outbound is what the check dials: here the link points
// where nothing listens, and only the outbound reaches the door.
func TestADoorCheckDialsTheBackendsOutbound(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)
	ctx := context.Background()
	dead := deadLink(t)

	if ms := e.CheckDoor(ctx, Check{Link: dead}); ms >= 0 {
		t.Fatalf("the dead link answered in %d ms", ms)
	}
	c := Check{Link: dead, DoorOutbound: doorEntry(t, link, "tcp")}
	if ms := e.CheckDoor(ctx, c); ms < 0 {
		t.Errorf("realPing through the backend's outbound failed")
	}
	if detail := e.CheckDoorDetail(ctx, c); detail["ms"].(int64) < 0 {
		t.Errorf("realPingDetail through the backend's outbound failed: %v", detail)
	}
	if hits.Load() < 2 {
		t.Errorf("%d probes reached the web server, want 2", hits.Load())
	}

	// A failed check of the outbound says how a plain connection to the
	// outbound's server went, not to the link's: here the link's port takes
	// connections and the closed door's refuses them.
	closeDoor()
	silent, _ := silentDoor(t)
	detail := e.CheckDoorDetail(ctx, Check{Link: silent, DoorOutbound: c.DoorOutbound})
	if detail["ms"].(int64) >= 0 || detail["tcp"] != "refused" {
		t.Errorf("closed door: %v, want a failure with tcp refused", detail)
	}
}

// When the config builder refuses the outbound, or the core will not start
// it, the check dials the link, as the tunnel does.
func TestARefusedDoorOutboundIsCheckedFromTheLink(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)
	ctx := context.Background()
	dead := deadLink(t)

	refused := map[string]string{
		// Not a protocol Fortiva serves: the builder refuses it.
		"protocol": editEntry(t, doorEntry(t, dead, "tcp"), func(e map[string]any) { outboundOf(e)["protocol"] = "socks" }),
		// A key off the lists.
		"key": editEntry(t, doorEntry(t, dead, "tcp"), func(e map[string]any) { outboundOf(e)["sendThrough"] = "192.0.2.1" }),
		// The pinned core removed the h2 transport and will not start it.
		"core": doorEntry(t, dead, "h2"),
		// Not JSON at all.
		"text": "not json",
	}
	for name, entry := range refused {
		c := Check{Link: link, DoorOutbound: entry}
		if ms := e.CheckDoor(ctx, c); ms < 0 {
			t.Errorf("%s: realPing did not fall back to the link", name)
		}
		if detail := e.CheckDoorDetail(ctx, c); detail["ms"].(int64) < 0 {
			t.Errorf("%s: realPingDetail did not fall back to the link: %v", name, detail)
		}
	}

	// A link the builder refuses fails the check even with a working
	// outbound, because the tunnel refuses that door too (config.buildDoor).
	h2Link := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=h2&security=none&encryption=none#h2", testUUID, freePort(t))
	if ms := e.CheckDoor(ctx, Check{Link: h2Link, DoorOutbound: doorEntry(t, link, "tcp")}); ms >= 0 {
		t.Errorf("a door the tunnel cannot dial read open in %d ms", ms)
	}
}

// An outbound that dials through the splitter tagged "fragment" and brings
// none is dialled with the app's split, which the app sends with every
// check. Without it no splitter answers to that tag, the outbound is
// refused, and the check falls back to the link.
func TestADoorCheckAppliesTheAppsSplit(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)
	ctx := context.Background()

	entry := editEntry(t, doorEntry(t, link, "tcp"), func(e map[string]any) {
		stream := outboundOf(e)["streamSettings"].(map[string]any)
		stream["sockopt"] = map[string]any{"dialerProxy": "fragment"}
	})
	dead := deadLink(t)
	if ms := e.CheckDoor(ctx, Check{Link: dead, DoorOutbound: entry, Splitter: "tlshello,10-20,1-2"}); ms < 0 {
		t.Error("the outbound with the app's split failed")
	}
	if ms := e.CheckDoor(ctx, Check{Link: dead, DoorOutbound: entry}); ms >= 0 {
		t.Errorf("without a split the outbound was still dialled (%d ms)", ms)
	}
	if ms := e.CheckDoor(ctx, Check{Link: dead, DoorOutbound: entry, Splitter: "tlshello,0-20,1-2"}); ms >= 0 {
		t.Errorf("a split the core refuses was used (%d ms)", ms)
	}
}

// The check waits as long as the app asks, within Android's bounds, and
// says how long it waited.
func TestADoorCheckHonoursItsWait(t *testing.T) {
	url, _, _ := web(t)
	e := testEngine(url)
	link, _ := silentDoor(t)
	ms := func(v int64) *int64 { return &v }

	for _, c := range []struct {
		ask       *int64
		said      string
		min, most time.Duration
	}{
		{ms(1200), "no answer in 1200 ms", 1100 * time.Millisecond, 2900 * time.Millisecond},
		{ms(4000), "no answer in 4000 ms", 3900 * time.Millisecond, 6 * time.Second},
		{ms(10), "no answer in 1000 ms", 900 * time.Millisecond, 2500 * time.Millisecond},
	} {
		started := time.Now()
		detail := e.CheckDoorDetail(context.Background(), Check{Link: link, TimeoutMs: c.ask})
		took := time.Since(started)
		if detail["ms"].(int64) >= 0 || detail["error"] != c.said {
			t.Errorf("timeoutMs %d: %v, want %q", *c.ask, detail, c.said)
		}
		if took < c.min || took > c.most {
			t.Errorf("timeoutMs %d: took %v, want %v to %v", *c.ask, took, c.min, c.most)
		}
		if detail["tcp"] != "ok" {
			t.Errorf("timeoutMs %d: the silent door takes TCP connections: %v", *c.ask, detail)
		}
	}
}

// startRaw starts a core from JSON text, for a test door with settings the
// engine's own types do not write.
func startRaw(t *testing.T, cfg map[string]any) {
	t.Helper()
	raw, err := json.Marshal(cfg)
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := confserial.DecodeJSONConfigStrict(bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	built, err := parsed.Build()
	if err != nil {
		t.Fatal(err)
	}
	instanceMu.Lock()
	inst, err := core.New(built)
	if err == nil {
		err = inst.Start()
	}
	instanceMu.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = inst.Close() })
}

// tlsDoor is door behind TLS with a certificate no system trusts, as a
// door the backend pins is. It returns the door's link, which cannot carry
// the pin, and the pin: the certificate's SHA-256 in hex.
func tlsDoor(t *testing.T, target, name string) (link, pin string) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: name},
		DNSNames:     []string{name},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	keyDER, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	lines := func(block *pem.Block) []string {
		return strings.Split(strings.TrimSpace(string(pem.EncodeToMemory(block))), "\n")
	}
	port := freePort(t)
	startRaw(t, map[string]any{
		"inbounds": []any{map[string]any{
			"tag": "door", "protocol": "vless", "listen": "127.0.0.1", "port": port,
			"settings": map[string]any{"clients": []any{map[string]any{"id": testUUID}}, "decryption": "none"},
			"streamSettings": map[string]any{
				"network": "tcp", "security": "tls",
				"tlsSettings": map[string]any{"certificates": []any{map[string]any{
					"certificate": lines(&pem.Block{Type: "CERTIFICATE", Bytes: der}),
					"key":         lines(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER}),
				}}},
			},
		}},
		"outbounds": []any{map[string]any{"tag": "out", "protocol": "freedom", "settings": map[string]any{
			"redirect":   target,
			"finalRules": []any{map[string]any{"action": "allow"}},
		}}},
	})
	sum := sha256.Sum256(der)
	link = fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=tls&sni=%s&encryption=none#pinned", testUUID, port, name)
	return link, hex.EncodeToString(sum[:])
}

// A shape a link cannot carry: a TLS door whose certificate the backend
// pins. Checked from its link, the certificate is not trusted and the door
// reads closed; checked with the backend's outbound, as the tunnel dials
// it, it reads open.
func TestADoorCheckOfAPinnedCertificate(t *testing.T) {
	url, addr, hits := web(t)
	const name = "door.example.net"
	link, pin := tlsDoor(t, addr, name)
	e := testEngine(url)
	ctx := context.Background()

	if detail := e.CheckDoorDetail(ctx, Check{Link: link}); detail["ms"].(int64) >= 0 {
		t.Fatalf("the link alone passed, so the test proves nothing: %v", detail)
	}
	entry := editEntry(t, doorEntry(t, link, "tcp"), func(e map[string]any) {
		stream := outboundOf(e)["streamSettings"].(map[string]any)
		stream["security"] = "tls"
		stream["tlsSettings"] = map[string]any{"serverName": name, "pinnedPeerCertSha256": pin}
	})
	detail := e.CheckDoorDetail(ctx, Check{Link: link, DoorOutbound: entry, Splitter: "tlshello,10-20,1-2"})
	if detail["ms"].(int64) < 0 {
		t.Fatalf("the pinned outbound failed: %v", detail)
	}
	if hits.Load() == 0 {
		t.Error("the probe never reached the web server")
	}
}
