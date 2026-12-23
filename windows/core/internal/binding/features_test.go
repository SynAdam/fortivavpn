package binding

// FortivaCore registers only the Xray-core features the engine imports
// (internal/engine/features.go): apple/main.go imports no Xray-core package
// of its own, and no test of this package, the engine or the calls imports
// main/distro (TestFortivaCoreImportsNoDistro). The other test files here
// import main/json for their test doors, which registers a configuration
// loader and no feature. So the core in these tests has the features the
// app's core has, and a configuration that needs one the list lacks fails
// here.

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"go/build"
	"go/parser"
	"go/token"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/app/proxyman"
	"github.com/xtls/xray-core/core"
	confserial "github.com/xtls/xray-core/infra/conf/serial"
	"github.com/xtls/xray-core/transport/internet"
	"github.com/xtls/xray-core/transport/internet/tagged"
	"github.com/xtls/xray-core/transport/internet/tcp"
	"google.golang.org/protobuf/proto"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

const (
	parityInputsFile = "../config/testdata/parity_inputs.jsonl"
	parityGapsFile   = "../config/testdata/parity_gaps.json"
	// The routing data the iOS extension passes as assetDir.
	iosGeoDir = "../../../../ios/core/geo"
)

// madeUpRealityKey is a well-formed REALITY public key (32 bytes) that
// belongs to no server.
var madeUpRealityKey = base64.RawURLEncoding.EncodeToString([]byte("fortiva-parity-test-key-32-bytes"))

// useIOSGeo points the core at the iOS app's routing data, which the
// configurations' routing rules name.
func useIOSGeo(t *testing.T) {
	t.Helper()
	dir, err := filepath.Abs(iosGeoDir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, "geosite.dat")); err != nil {
		t.Fatalf("no iOS routing data in %s: %v", dir, err)
	}
	t.Setenv("XRAY_LOCATION_ASSET", dir)
}

// newCore reads cfg as the engine does when it starts a tunnel
// (engine/instance.go): the core's strict JSON reader, then Build, then
// core.New, which makes every inbound, outbound and routing rule. Nothing
// is started. The core's log is off, as in the engine.
func newCore(cfg *xray.Config) (*core.Instance, *core.Config, error) {
	c := *cfg
	c.Log = &xray.Log{LogLevel: "none", Access: "none"}
	raw, err := json.Marshal(&c)
	if err != nil {
		return nil, nil, err
	}
	if raw, err = wellFormedRealityKeys(raw); err != nil {
		return nil, nil, err
	}
	parsed, err := confserial.DecodeJSONConfigStrict(bytes.NewReader(raw))
	if err != nil {
		return nil, nil, fmt.Errorf("configuration: %w", err)
	}
	built, err := parsed.Build()
	if err != nil {
		return nil, nil, fmt.Errorf("configuration: %w", err)
	}
	inst, err := core.New(built)
	if err != nil {
		return nil, nil, fmt.Errorf("core: %w", err)
	}
	return inst, built, nil
}

// wellFormedRealityKeys puts madeUpRealityKey in place of every REALITY
// public key that is not 32 bytes, as config/parity_test.go does: the
// parity inputs carry keys that only look like one, which the core
// refuses. Each outbound is held as raw JSON (xray.Outbound.Raw) or as
// fields, so the whole configuration is read back first.
func wellFormedRealityKeys(raw []byte) ([]byte, error) {
	var cfg map[string]any
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return nil, err
	}
	outs, _ := cfg["outbounds"].([]any)
	for _, o := range outs {
		m, _ := o.(map[string]any)
		ss, _ := m["streamSettings"].(map[string]any)
		rs, _ := ss["realitySettings"].(map[string]any)
		if rs == nil {
			continue
		}
		key, _ := rs["publicKey"].(string)
		if key == "" {
			continue
		}
		if b, err := base64.RawURLEncoding.DecodeString(key); err != nil || len(b) != 32 {
			rs["publicKey"] = madeUpRealityKey
		}
	}
	return json.Marshal(cfg)
}

// load is newCore for a configuration that is only made and closed.
func load(cfg *xray.Config) error {
	inst, _, err := newCore(cfg)
	if err != nil {
		return err
	}
	return inst.Close()
}

// withTun is the configuration the extension's tunnel runs once attached:
// the built one with its TUN inbound.
func withTun(b *config.Built) *xray.Config {
	c := *b.Config
	c.Inbounds = append(slices.Clone(c.Inbounds), b.Tun)
	return &c
}

// buildIOS builds req as the iOS "prepare" call does: the extension's
// adapter, and names looked up from answers.
func buildIOS(req config.Request, answers map[string][]string) (*config.Built, error) {
	resolve := func(_ context.Context, host string) ([]netip.Addr, error) {
		list, ok := answers[host]
		if !ok {
			return nil, errors.New("no such host")
		}
		var out []netip.Addr
		for _, a := range list {
			addr, err := netip.ParseAddr(a)
			if err != nil {
				return nil, err
			}
			out = append(out, addr)
		}
		return out, nil
	}
	return config.BuildWith(context.Background(), req, resolve, config.IOSAdapter)
}

// variant is one configuration the engine may start for a request.
type variant struct {
	name string
	cfg  *xray.Config
}

// variants are the configurations Engine.prepare may start for req, and
// config.Ping's for each of its links.
func variants(req config.Request, answers map[string][]string) ([]variant, error) {
	built, err := buildIOS(req, answers)
	if err != nil {
		return nil, err
	}
	out := []variant{{"as built", withTun(built)}}
	if built.DoorOutbounds {
		links := req
		links.DoorOutbounds = nil
		again, err := buildIOS(links, answers)
		if err != nil {
			return nil, fmt.Errorf("from the links: %w", err)
		}
		out = append(out, variant{"from the links", withTun(again)})
	}
	if len(built.Doors) > 1 {
		alone, err := buildIOS(config.Request{Link: req.Link, DNS: req.DNS, BlockAdult: req.BlockAdult, DirectCountry: req.DirectCountry}, answers)
		if err != nil {
			return nil, fmt.Errorf("the chosen door alone: %w", err)
		}
		out = append(out, variant{"the chosen door alone", withTun(alone)})
	}
	links := append([]string{req.Link}, req.Alternates...)
	for i, link := range links[:min(len(links), 1+config.MaxAlternates)] {
		if check, err := config.Ping(link); err == nil {
			out = append(out, variant{"the check of door " + strconv.Itoa(i), check})
		}
	}
	return out, nil
}

// parityInput is a line of parity_inputs.jsonl (config/parity_test.go). An
// unknown field fails the test, so a new kind of input is not left out.
type parityInput struct {
	ID             string              `json:"id"`
	Covers         string              `json:"covers"`
	Link           string              `json:"link"`
	Alternates     []string            `json:"alternates"`
	Exits          []string            `json:"exits"`
	Penalties      []json.Number       `json:"penalties"`
	DoorOutbounds  []json.RawMessage   `json:"doorOutbounds"`
	BlockAdult     bool                `json:"block_adult"`
	DirectCountry  string              `json:"direct_country"`
	DNS            string              `json:"dns"`
	OwnDoors       []int               `json:"own_doors"`
	MoveBackEveryS *int                `json:"move_back_every_s"`
	Resolve        map[string][]string `json:"resolve"`
}

// params is the input as the app's connect parameters, the names
// config/parity_test.go's connectParams gives them.
func (in parityInput) params() ([]byte, error) {
	p := map[string]any{"link": in.Link}
	if len(in.Alternates) > 0 {
		p["alternates"] = in.Alternates
	}
	if len(in.Exits) > 0 {
		p["exits"] = in.Exits
	}
	if len(in.Penalties) > 0 {
		p["penalties"] = in.Penalties
	}
	var dns []string
	for _, s := range strings.Split(in.DNS, ",") {
		if s = strings.TrimSpace(s); s != "" {
			dns = append(dns, s)
		}
	}
	if len(dns) > 0 {
		p["dns"] = dns
	}
	if in.BlockAdult {
		p["blockAdult"] = true
	}
	if in.DirectCountry != "" {
		p["directCountry"] = in.DirectCountry
	}
	var outbounds []string
	for _, raw := range in.DoorOutbounds {
		var text string
		if err := json.Unmarshal(raw, &text); err == nil {
			outbounds = append(outbounds, text)
			continue
		}
		var compact bytes.Buffer
		if err := json.Compact(&compact, raw); err != nil {
			return nil, err
		}
		outbounds = append(outbounds, compact.String())
	}
	if slices.ContainsFunc(outbounds, func(s string) bool { return s != "" }) {
		p["doorOutbounds"] = outbounds
	}
	if len(in.OwnDoors) > 0 {
		p["ownDoors"] = in.OwnDoors
	}
	if in.MoveBackEveryS != nil {
		p["moveBackEverySec"] = *in.MoveBackEveryS
	}
	return json.Marshal(p)
}

func readParityInputs(t *testing.T) []parityInput {
	t.Helper()
	f, err := os.Open(parityInputsFile)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	var out []parityInput
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 1<<20), 1<<20)
	for n := 1; sc.Scan(); n++ {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}
		var in parityInput
		dec := json.NewDecoder(bytes.NewReader(line))
		dec.DisallowUnknownFields()
		dec.UseNumber()
		if err := dec.Decode(&in); err != nil {
			t.Fatalf("%s line %d: %v", parityInputsFile, n, err)
		}
		out = append(out, in)
	}
	if err := sc.Err(); err != nil {
		t.Fatal(err)
	}
	return out
}

// refusedByTheCore is the inputs parity_gaps.json lists under "load": the
// pinned core refuses the configuration Go builds for them with every
// feature registered (config.TestParityConfigsLoad).
func refusedByTheCore(t *testing.T) map[string]bool {
	t.Helper()
	raw, err := os.ReadFile(parityGapsFile)
	if err != nil {
		t.Fatal(err)
	}
	var gaps struct {
		Load []struct {
			ID string `json:"id"`
		} `json:"load"`
	}
	if err := json.Unmarshal(raw, &gaps); err != nil {
		t.Fatal(err)
	}
	out := map[string]bool{}
	for _, e := range gaps.Load {
		out[e.ID] = true
	}
	return out
}

// Every parity input is built as the iOS "prepare" call builds it, and
// every configuration the engine may start for it is made in the core.
func TestTheCoreLoadsEveryParityConfig(t *testing.T) {
	useIOSGeo(t)
	refused := refusedByTheCore(t)
	built, notBuilt, loaded := 0, 0, 0
	for _, in := range readParityInputs(t) {
		params, err := in.params()
		if err != nil {
			t.Fatalf("%s: %v", in.ID, err)
		}
		var req config.Request
		if err := calls.Decode(params, &req); err != nil {
			t.Fatalf("%s: %v", in.ID, err)
		}
		list, err := variants(req, in.Resolve)
		if err != nil {
			// A link the reader refuses, or one this build leaves out
			// (Shadowsocks 2022 on iOS): the app never starts it.
			notBuilt++
			continue
		}
		built++
		for _, v := range list {
			if err := load(v.cfg); err != nil {
				if !refused[in.ID] {
					t.Errorf("%s, %s: %v", in.ID, v.name, err)
				}
				continue
			}
			loaded++
		}
	}
	t.Logf("%d inputs built, %d configurations made in the core; %d inputs not built", built, loaded, notBuilt)
	if built < 150 {
		t.Errorf("only %d parity inputs built", built)
	}
}

// doorShape is a door entry, the outbound the backend gives a door and its
// helpers, as the app passes it.
type doorShape struct {
	name     string
	outbound map[string]any
	helpers  []any
}

func (s doorShape) entry(t *testing.T) string {
	t.Helper()
	e := map[string]any{"outbound": s.outbound}
	if s.helpers != nil {
		e["helper_outbounds"] = s.helpers
	}
	raw, err := json.Marshal(e)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// doorSettings is each door protocol's settings for one server.
var doorSettings = map[string]func() map[string]any{
	"vless": func() map[string]any {
		return map[string]any{"vnext": []any{map[string]any{"address": "203.0.113.7", "port": 443,
			"users": []any{map[string]any{"id": testUUID, "encryption": "none", "level": 8}}}}}
	},
	"vmess": func() map[string]any {
		return map[string]any{"vnext": []any{map[string]any{"address": "203.0.113.7", "port": 443,
			"users": []any{map[string]any{"id": testUUID, "security": "auto", "alterId": 0}}}}}
	},
	"trojan": func() map[string]any {
		return map[string]any{"servers": []any{map[string]any{"address": "203.0.113.7", "port": 443, "password": "made-up"}}}
	},
	"shadowsocks": func() map[string]any {
		return map[string]any{"servers": []any{map[string]any{"address": "203.0.113.7", "port": 443,
			"method": "aes-128-gcm", "password": "made-up"}}}
	},
}

// doorStreams are the transports a door outbound may name, with settings.
// reality says whether the core takes REALITY over it.
var doorStreams = []struct {
	network  string
	settings map[string]any
	reality  bool
}{
	{"tcp", nil, true},
	{"raw", nil, true},
	{"tcp", map[string]any{"tcpSettings": map[string]any{"header": map[string]any{"type": "http",
		"request": map[string]any{"version": "1.1", "method": "GET", "path": []any{"/"},
			"headers": map[string]any{"Host": []any{"cdn.example.net"}}}}}}, false},
	{"ws", map[string]any{"wsSettings": map[string]any{"path": "/ws", "headers": map[string]any{"Host": "cdn.example.net"}}}, false},
	{"httpupgrade", map[string]any{"httpupgradeSettings": map[string]any{"path": "/up", "host": "cdn.example.net"}}, false},
	{"xhttp", map[string]any{"xhttpSettings": map[string]any{"path": "/x", "host": "cdn.example.net", "mode": "auto"}}, true},
	{"splithttp", map[string]any{"splithttpSettings": map[string]any{"path": "/x"}}, true},
	{"grpc", map[string]any{"grpcSettings": map[string]any{"serviceName": "svc", "multiMode": true}}, true},
	{"kcp", map[string]any{"kcpSettings": map[string]any{"mtu": 1350, "tti": 50, "uplinkCapacity": 12, "downlinkCapacity": 100}}, false},
}

// doorShapes is every door protocol over every transport, each with no
// security, TLS and, where the core takes it, REALITY; then one door with
// each other setting a door entry may hold; then the entries of the door
// tests in config and engine.
func doorShapes() []doorShape {
	var out []doorShape
	for _, protocol := range []string{"vless", "vmess", "trojan", "shadowsocks"} {
		for _, st := range doorStreams {
			securities := []string{"none", "tls"}
			if st.reality {
				securities = append(securities, "reality")
			}
			for _, security := range securities {
				stream := map[string]any{"network": st.network, "security": security}
				for k, v := range st.settings {
					stream[k] = v
				}
				switch security {
				case "tls":
					stream["tlsSettings"] = map[string]any{"serverName": "cdn.example.net", "fingerprint": "chrome", "alpn": []any{"http/1.1"}}
				case "reality":
					stream["realitySettings"] = map[string]any{"serverName": "www.example.com", "fingerprint": "chrome",
						"publicKey": madeUpRealityKey, "shortId": "6ba85179e30d4fc2", "spiderX": "/"}
				}
				out = append(out, doorShape{
					name:     fmt.Sprintf("%s over %s (%s)", protocol, st.network, security),
					outbound: map[string]any{"tag": "proxy", "protocol": protocol, "settings": doorSettings[protocol](), "streamSettings": stream},
				})
			}
		}
	}

	wsTLS := func() map[string]any {
		return map[string]any{
			"tag": "proxy", "protocol": "vless", "settings": doorSettings["vless"](),
			"streamSettings": map[string]any{
				"network": "ws", "security": "tls",
				"wsSettings":  map[string]any{"path": "/ws", "headers": map[string]any{"Host": "cdn.example.net"}},
				"tlsSettings": map[string]any{"serverName": "cdn.example.net", "fingerprint": "chrome"},
			},
		}
	}
	stream := func(o map[string]any) map[string]any { return o["streamSettings"].(map[string]any) }
	splitter := map[string]any{
		"tag": "fragment", "protocol": "freedom",
		"settings":       map[string]any{"fragment": map[string]any{"packets": "tlshello", "length": "100-200", "interval": "10-20"}},
		"streamSettings": map[string]any{"network": "tcp", "sockopt": map[string]any{"TcpNoDelay": true, "mark": 255}},
	}

	vision := map[string]any{
		"tag": "proxy", "protocol": "vless",
		"settings": map[string]any{"vnext": []any{map[string]any{"address": "203.0.113.7", "port": 443,
			"users": []any{map[string]any{"id": testUUID, "encryption": "none", "flow": "xtls-rprx-vision"}}}}},
		"streamSettings": map[string]any{"network": "tcp", "security": "reality",
			"realitySettings": map[string]any{"serverName": "www.example.com", "fingerprint": "chrome",
				"publicKey": madeUpRealityKey, "shortId": "6ba85179e30d4fc2"}},
	}
	out = append(out, doorShape{name: "vless with Vision over REALITY", outbound: vision})

	split := wsTLS()
	stream(split)["sockopt"] = map[string]any{"dialerProxy": "fragment"}
	split["mux"] = map[string]any{"enabled": false, "concurrency": -1}
	out = append(out, doorShape{name: "dialling through a TLS hello splitter", outbound: split, helpers: []any{splitter}})

	masked := wsTLS()
	stream(masked)["finalmask"] = map[string]any{"tcp": []any{map[string]any{"type": "fragment",
		"settings": map[string]any{"packets": "tlshello", "length": "10-20", "delay": "1-2"}}}}
	out = append(out, doorShape{name: "a finalmask fragment", outbound: masked})

	muxed := wsTLS()
	muxed["mux"] = map[string]any{"enabled": true, "concurrency": 8, "xudpConcurrency": 16, "xudpProxyUDP443": "reject"}
	out = append(out, doorShape{name: "mux and XUDP", outbound: muxed})

	sockopt := wsTLS()
	stream(sockopt)["sockopt"] = map[string]any{
		"domainStrategy": "UseIPv4", "tcpFastOpen": true, "tcpKeepAliveInterval": 15, "tcpKeepAliveIdle": 300,
		"tcpCongestion": "bbr", "tcpUserTimeout": 10000, "tcpMaxSeg": 1440, "tcpWindowClamp": 600, "tcpMptcp": true,
		"happyEyeballs": map[string]any{"prioritizeIPv6": false, "tryDelayMs": 250, "interleave": 1, "maxConcurrentTry": 4},
	}
	out = append(out, doorShape{name: "socket options", outbound: sockopt})

	download := map[string]any{
		"tag": "proxy", "protocol": "vless", "settings": doorSettings["vless"](),
		"streamSettings": map[string]any{"network": "xhttp", "security": "tls",
			"tlsSettings": map[string]any{"serverName": "cdn.example.net", "fingerprint": "chrome"},
			"xhttpSettings": map[string]any{"path": "/x", "mode": "packet-up", "extra": map[string]any{
				"xPaddingBytes": "100-1000",
				"xmux":          map[string]any{"maxConcurrency": "16-32"},
				"downloadSettings": map[string]any{"address": "198.51.100.9", "port": 443, "network": "xhttp", "security": "tls",
					"tlsSettings":   map[string]any{"serverName": "dl.example.net"},
					"xhttpSettings": map[string]any{"path": "/d"}},
			}},
		},
	}
	out = append(out, doorShape{name: "xhttp with a download path", outbound: download})

	// config/doors_test.go: backendOutbound, and the kcp door as the
	// backend writes it (TestAKCPDoorOutbound).
	backend := wsTLS()
	stream(backend)["tlsSettings"].(map[string]any)["allowInsecure"] = false
	stream(backend)["tlsSettings"].(map[string]any)["show"] = false
	stream(backend)["sockopt"] = map[string]any{"dialerProxy": "fragment"}
	backend["mux"] = map[string]any{"enabled": false, "concurrency": -1}
	out = append(out, doorShape{name: "config/doors_test.go backendOutbound", outbound: backend, helpers: []any{splitter}})
	kcp := map[string]any{"tag": "proxy", "protocol": "vless", "settings": doorSettings["vless"](),
		"streamSettings": map[string]any{"network": "kcp", "security": "none", "kcpSettings": map[string]any{
			"mtu": 1350, "tti": 50, "uplinkCapacity": 12, "downlinkCapacity": 100,
			"congestion": false, "readBufferSize": 1, "writeBufferSize": 1}}}
	out = append(out, doorShape{name: "config/doors_test.go kcp as the backend writes it", outbound: kcp})
	// engine/doors_test.go: doorEntry.
	plain := map[string]any{"tag": "proxy", "protocol": "vless", "settings": doorSettings["vless"](),
		"streamSettings": map[string]any{"network": "tcp", "security": "none"}}
	out = append(out, doorShape{name: "engine/doors_test.go doorEntry", outbound: plain})
	return out
}

// Every door entry shape below is used by the builder, alone and in a
// group, and made in the core.
func TestTheCoreLoadsEveryDoorOutboundShape(t *testing.T) {
	useIOSGeo(t)
	const link = "vless://" + testUUID + "@192.0.2.10:443?type=tcp&security=none&encryption=none#door"
	const other = "vless://" + testUUID + "@192.0.2.11:443?type=ws&security=tls&sni=cdn.example.net&path=%2Fws#other"
	shapes := doorShapes()
	for _, s := range shapes {
		entry := s.entry(t)
		for _, req := range []config.Request{
			{Link: link, DoorOutbounds: []string{entry}},
			{Link: link, Alternates: []string{other}, DoorOutbounds: []string{entry, ""}},
		} {
			built, err := buildIOS(req, nil)
			if err != nil {
				t.Errorf("%s: %v", s.name, err)
				continue
			}
			if !built.DoorOutbounds || len(built.OutboundsUnused) > 0 {
				t.Errorf("%s: the entry was not used: %v", s.name, built.OutboundsUnused)
				continue
			}
			if err := load(withTun(built)); err != nil {
				t.Errorf("%s, %d doors: %v", s.name, len(built.Doors), err)
			}
		}
	}
	t.Logf("%d door entry shapes", len(shapes))
}

// Some features are looked up only when a connection is dialled, which
// core.New does not do: tagged.Dialer, which the autoselect group dials its
// members with; the tcp transport's headers; and the UDP dialer.
func TestTheCoreHasWhatItDialsWith(t *testing.T) {
	useIOSGeo(t)
	if tagged.Dialer == nil {
		t.Error("tagged.Dialer is not set: the autoselect group could not dial its members")
	}

	for _, link := range []string{
		"vless://" + testUUID + "@192.0.2.10:443?type=tcp&security=none&encryption=none#none",
		"vless://" + testUUID + "@192.0.2.10:443?type=tcp&headerType=http&host=cdn.example.net&path=%2F&security=none&encryption=none#http",
	} {
		cfg, err := config.Ping(link)
		if err != nil {
			t.Fatal(err)
		}
		inst, built, err := newCore(cfg)
		if err != nil {
			t.Fatal(err)
		}
		inst.Close()
		header, err := tcpHeader(built)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := internet.CreateConnectionAuthenticator(header); err != nil {
			t.Errorf("%s: the tcp header cannot be made: %v", link, err)
		}
	}

	// A UDP packet out of the direct outbound, to an echo on this machine.
	echo, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		buf := make([]byte, 1500)
		for {
			n, from, err := echo.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _ = echo.WriteTo(buf[:n], from)
		}
	}()
	inst, _, err := newCore(&xray.Config{Outbounds: []xray.Outbound{{
		Tag: config.DirectTag, Protocol: "freedom",
		// The core refuses to send to this machine's own addresses
		// unless told otherwise.
		Settings: map[string]any{"finalRules": []any{map[string]any{"action": "allow"}}},
	}}})
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()
	if err := inst.Start(); err != nil {
		t.Fatal(err)
	}
	conn, err := core.DialUDP(context.Background(), inst)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if _, err := conn.WriteTo([]byte("fortiva"), echo.LocalAddr()); err != nil {
		t.Fatal(err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	buf := make([]byte, 64)
	n, _, err := conn.ReadFrom(buf)
	if err != nil || string(buf[:n]) != "fortiva" {
		t.Errorf("no UDP echo through the direct outbound: %q, %v", buf[:n], err)
	}
}

// tcpHeader is the header of the tcp transport of c's first outbound.
func tcpHeader(c *core.Config) (proto.Message, error) {
	if len(c.Outbound) == 0 {
		return nil, errors.New("no outbound")
	}
	sender, err := c.Outbound[0].SenderSettings.GetInstance()
	if err != nil {
		return nil, err
	}
	s, ok := sender.(*proxyman.SenderConfig)
	if !ok || s.StreamSettings == nil {
		return nil, errors.New("no stream settings")
	}
	for _, ts := range s.StreamSettings.TransportSettings {
		if ts.ProtocolName != "tcp" {
			continue
		}
		settings, err := ts.Settings.GetInstance()
		if err != nil {
			return nil, err
		}
		tcpConfig, ok := settings.(*tcp.Config)
		if !ok || tcpConfig.HeaderSettings == nil {
			return nil, errors.New("no tcp header")
		}
		return tcpConfig.HeaderSettings.GetInstance()
	}
	return nil, errors.New("no tcp settings")
}

// What these tests rest on: FortivaCore imports no Xray-core package of its
// own, and no test of the packages that run its configurations imports
// main/distro, which would register every feature.
func TestFortivaCoreImportsNoDistro(t *testing.T) {
	imports := func(path string) []string {
		t.Helper()
		f, err := parser.ParseFile(token.NewFileSet(), path, nil, parser.ImportsOnly)
		if err != nil {
			t.Fatal(err)
		}
		var out []string
		for _, spec := range f.Imports {
			p, _ := strconv.Unquote(spec.Path.Value)
			out = append(out, p)
		}
		return out
	}
	for _, p := range imports("../../apple/main.go") {
		if strings.HasPrefix(p, "github.com/xtls/xray-core/") {
			t.Errorf("apple/main.go imports %s; import Xray-core features in internal/engine/features.go", p)
		}
	}
	var files []string
	for _, dir := range []string{".", "../engine", "../calls"} {
		list, err := filepath.Glob(filepath.Join(dir, "*_test.go"))
		if err != nil {
			t.Fatal(err)
		}
		files = append(files, list...)
	}
	if len(files) == 0 {
		t.Fatal("no test files found")
	}
	for _, f := range files {
		for _, p := range imports(f) {
			if strings.HasPrefix(p, "github.com/xtls/xray-core/main/distro") {
				t.Errorf("%s imports %s, which registers every feature", f, p)
			}
		}
	}
}

// FortivaCore may hold only the windows/core packages that
// ios/core/licence_hold.sh names, because LICENSING.md puts only those
// under the iOS terms. ios/core/build.sh refuses an iOS build that holds
// another; this says so in the Go tests, which every change here runs.
func TestFortivaCoreHoldsOnlyTheNamedPackages(t *testing.T) {
	const module = "github.com/fortiva/fortiva-vpn-clients/windows/core/"
	ctx := build.Default
	ctx.GOOS, ctx.GOARCH, ctx.CgoEnabled = "ios", "arm64", true
	ctx.BuildTags = []string{"fortiva_nogpl"}
	var held []string
	var walk func(pkg string)
	walk = func(pkg string) {
		if slices.Contains(held, pkg) {
			return
		}
		held = append(held, pkg)
		p, err := ctx.ImportDir(filepath.Join("../..", pkg), 0)
		if err != nil {
			t.Fatal(err)
		}
		for _, imp := range p.Imports {
			if rest, ok := strings.CutPrefix(imp, module); ok {
				walk(rest)
			}
		}
	}
	walk("apple")
	slices.Sort(held)

	script, err := os.ReadFile("../../../../ios/core/licence_hold.sh")
	if err != nil {
		t.Fatal(err)
	}
	_, list, ok := strings.Cut(string(script), "readonly PACKAGES=(\n")
	list, _, _ = strings.Cut(list, ")")
	named := strings.Fields(list)
	slices.Sort(named)
	if !ok || len(named) == 0 {
		t.Fatal("no PACKAGES list in ios/core/licence_hold.sh")
	}
	if !slices.Equal(held, named) {
		t.Fatalf("FortivaCore is built from %v, and ios/core/licence_hold.sh names %v. Keep the iOS build to the named packages, or ask for LICENSING.md's grant first", held, named)
	}
}
