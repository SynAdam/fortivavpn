package config

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/xtls/xray-core/infra/conf"
	"github.com/xtls/xray-core/infra/conf/serial"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// The routing rules name geoip: and geosite: lists, which the core resolves
// out of the staged databases when it builds a configuration.
func TestMain(m *testing.M) {
	assets, err := filepath.Abs("../../.assets")
	if err != nil {
		panic(err)
	}
	if _, err := os.Stat(filepath.Join(assets, "geosite.dat")); err != nil {
		fmt.Fprintln(os.Stderr, "run windows/core/stage.sh first: it stages the routing data these tests build against")
		os.Exit(1)
	}
	os.Setenv("XRAY_LOCATION_ASSET", assets)
	os.Exit(m.Run())
}

const (
	wsTLS = "vless://11111111-2222-3333-4444-555555555555@198.51.100.215:443" +
		"?type=ws&security=tls&encryption=none&sni=cdn-11.example.com&fp=chrome" +
		"&path=%2Fws&host=cdn-11.example.com&fragment=tlshello,10-20,1-2#Fortiva%20FI%20Helsinki"
	tcpReality = "vless://11111111-2222-3333-4444-555555555555@fi1.example.net:443" +
		"?type=tcp&security=reality&encryption=none&sni=www.sony.com&fp=chrome" +
		"&pbk=SbVKOEMjK0sIlbwg4akyBg5mL5KZwwB-ed4eEE7YnRc&sid=6ba85179e30d4fc2&spx=%2F&flow=xtls-rprx-vision#door"
	xhttpReality = "vless://11111111-2222-3333-4444-555555555555@198.51.100.202:8443" +
		"?type=xhttp&security=reality&encryption=none&sni=www.sony.com&fp=chrome" +
		"&pbk=SbVKOEMjK0sIlbwg4akyBg5mL5KZwwB-ed4eEE7YnRc&sid=6ba85179e30d4fc2" +
		"&path=%2Fx&host=www.sony.com&mode=auto&extra=%7B%22xPaddingBytes%22%3A%22100-1000%22%7D#door"
)

func fakeResolver(answers map[string][]string) Resolver {
	return func(_ context.Context, host string) ([]netip.Addr, error) {
		list, ok := answers[host]
		if !ok {
			return nil, errors.New("no such host")
		}
		var out []netip.Addr
		for _, a := range list {
			out = append(out, netip.MustParseAddr(a))
		}
		return out, nil
	}
}

var noLookups Resolver = func(_ context.Context, host string) ([]netip.Addr, error) {
	return nil, fmt.Errorf("unexpected lookup of %s", host)
}

// loadStrict runs v through the core's own JSON loader, refusing unknown
// fields, and builds it: what the core does at connect, so a field the core
// does not know or a value it refuses fails here instead.
func loadStrict(t *testing.T, v *xray.Config) {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := serial.DecodeJSONConfigStrict(bytes.NewReader(raw))
	if err != nil {
		t.Fatalf("core refuses the JSON: %v\n%s", err, raw)
	}
	if _, err := cfg.Build(); err != nil {
		t.Fatalf("core refuses the configuration: %v\n%s", err, raw)
	}
}

func loadInbound(t *testing.T, in xray.Inbound) {
	t.Helper()
	raw, err := json.Marshal(in)
	if err != nil {
		t.Fatal(err)
	}
	var detour conf.InboundDetourConfig
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&detour); err != nil {
		t.Fatalf("core refuses the inbound JSON: %v\n%s", err, raw)
	}
	if _, err := detour.Build(); err != nil {
		t.Fatalf("core refuses the inbound: %v\n%s", err, raw)
	}
}

func outbound(t *testing.T, c *xray.Config, tag string) xray.Outbound {
	t.Helper()
	for _, o := range c.Outbounds {
		if o.Tag == tag {
			return o
		}
	}
	t.Fatalf("no outbound %q", tag)
	return xray.Outbound{}
}

func TestSingleDoor(t *testing.T) {
	built, err := Build(context.Background(), Request{Link: wsTLS}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	loadInbound(t, built.Tun)

	var tags []string
	for _, o := range built.Config.Outbounds {
		tags = append(tags, o.Tag)
	}
	if want := []string{"proxy", "direct", "block"}; !reflect.DeepEqual(tags, want) {
		t.Errorf("outbounds %v, want %v", tags, want)
	}
	if !reflect.DeepEqual(built.Doors, []string{"proxy"}) {
		t.Errorf("doors %v", built.Doors)
	}

	proxy := outbound(t, built.Config, "proxy")
	s := proxy.StreamSettings
	if s.Network != "ws" || s.Security != "tls" {
		t.Errorf("network %q security %q", s.Network, s.Security)
	}
	if s.WSSettings.Path != "/ws" || s.WSSettings.Headers["Host"] != "cdn-11.example.com" {
		t.Errorf("ws settings %+v", s.WSSettings)
	}
	if s.TLSSettings.ServerName != "cdn-11.example.com" || s.TLSSettings.Fingerprint != "chrome" {
		t.Errorf("tls settings %+v", s.TLSSettings)
	}
	// The link's fragment=tlshello,10-20,1-2 splits the hello in the door's
	// own stream, with the same sizes and gaps.
	var mask struct {
		TCP []struct {
			Type     string            `json:"type"`
			Settings map[string]string `json:"settings"`
		} `json:"tcp"`
	}
	if err := json.Unmarshal(s.FinalMask, &mask); err != nil || len(mask.TCP) != 1 {
		t.Fatalf("finalmask %s: %v", s.FinalMask, err)
	}
	if want := map[string]string{"packets": "tlshello", "length": "10-20", "delay": "1-2"}; mask.TCP[0].Type != "fragment" || !reflect.DeepEqual(mask.TCP[0].Settings, want) {
		t.Errorf("split %+v, want fragment %v", mask.TCP[0], want)
	}

	rules := built.Config.Routing.Rules
	if rules[0].Port != "53" || !reflect.DeepEqual(rules[0].IP, []string{DefaultDNS}) || rules[0].OutboundTag != "proxy" {
		t.Errorf("first rule should send lookups through the tunnel: %+v", rules[0])
	}
	if want := []string{"10.102.111.0/30", "224.0.0.0/4", "255.255.255.255/32"}; !reflect.DeepEqual(rules[1].IP, want) || rules[1].OutboundTag != "block" {
		t.Errorf("second rule should refuse the adapter's own network, want %v: %+v", want, rules[1])
	}
	if last := rules[len(rules)-1]; !reflect.DeepEqual(last.IP, []string{"::/0"}) || last.OutboundTag != "block" {
		t.Errorf("last rule should refuse IPv6: %+v", last)
	}

	tun := built.Tun.Settings.(xray.TunSettings)
	if tun.AutoOutboundsInterface == nil || *tun.AutoOutboundsInterface != "" {
		t.Error("the core must not pick the outbound interface itself")
	}
	if !reflect.DeepEqual(tun.DNS, []string{DefaultDNS}) {
		t.Errorf("adapter DNS %v", tun.DNS)
	}
	if !built.Tun.Sniffing.RouteOnly {
		t.Error("sniffing must be route-only")
	}
}

func TestGroupOfDoors(t *testing.T) {
	built, err := Build(context.Background(), Request{
		Link:       wsTLS,
		Alternates: []string{tcpReality, xhttpReality},
		Exits:      []string{"10", "10", " "},
		Penalties:  []int64{0, 1500, -5},
	}, fakeResolver(map[string][]string{"fi1.example.net": {"2001:db8:f21::1", "203.0.113.223"}}))
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)

	if want := []string{"proxy@0", "proxy@1", "proxy@2"}; !reflect.DeepEqual(built.Doors, want) {
		t.Errorf("doors %v, want %v", built.Doors, want)
	}
	group := outbound(t, built.Config, "proxy")
	if group.Protocol != "autoselect" {
		t.Fatalf("proxy is %q, want the autoselect group", group.Protocol)
	}
	settings := group.Settings.(xray.AutoSelectSettings)
	if settings.Initial != "proxy@0" || settings.MinDwell != "10m" || settings.ProbeURL != ProbeURL {
		t.Errorf("group settings %+v", settings)
	}
	if want := map[string]string{"proxy@0": "10", "proxy@1": "10"}; !reflect.DeepEqual(settings.Exits, want) {
		t.Errorf("exits %v, want %v (a blank exit is unknown, not a server)", settings.Exits, want)
	}
	if want := map[string]int32{"proxy@1": 1500}; !reflect.DeepEqual(settings.Penalties, want) {
		t.Errorf("penalties %v, want %v (0 or less is no penalty)", settings.Penalties, want)
	}

	// A door that dials a name has it looked up now, and dials the IPv4
	// address it got: once the tunnel is up, a lookup would go through the
	// tunnel the door is meant to carry.
	if got := outbound(t, built.Config, "proxy@1").Settings.(xray.VLESSSettings).Vnext[0].Address; got != "203.0.113.223" {
		t.Errorf("door dials %q, want 203.0.113.223", got)
	}
	reality := outbound(t, built.Config, "proxy@1").StreamSettings
	if reality.RealitySettings.ServerName != "www.sony.com" {
		t.Errorf("the name the door presents must stay the link's: %+v", reality.RealitySettings)
	}
	if reality.RealitySettings.PublicKey == "" || reality.RealitySettings.SpiderX != "/" {
		t.Errorf("reality settings %+v", reality.RealitySettings)
	}
	user := outbound(t, built.Config, "proxy@1").Settings.(xray.VLESSSettings).Vnext[0].Users[0]
	if user.Flow != "xtls-rprx-vision" {
		t.Errorf("flow %q", user.Flow)
	}
	xhttp := outbound(t, built.Config, "proxy@2").StreamSettings.XHTTPSettings
	if xhttp.Mode != "auto" || string(xhttp.Extra) != `{"xPaddingBytes":"100-1000"}` {
		t.Errorf("xhttp settings %+v extra %s", xhttp, xhttp.Extra)
	}
}

func TestBadAlternateIsSkipped(t *testing.T) {
	built, err := Build(context.Background(), Request{
		Link:       wsTLS,
		Alternates: []string{"vmess://abc", tcpReality, xhttpReality},
		Exits:      []string{"10", "11", "12", "13"},
		Penalties:  []int64{0, 800, 900, 1000},
	}, fakeResolver(nil))
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	// The vmess link is refused and fi1.example.net does not resolve.
	if want := []string{"proxy@0", "proxy@3"}; !reflect.DeepEqual(built.Doors, want) {
		t.Errorf("doors %v, want %v", built.Doors, want)
	}
	if len(built.Skipped) != 2 || !strings.Contains(built.Skipped[2], "resolve fi1.example.net") {
		t.Errorf("skipped %v", built.Skipped)
	}
	group := outbound(t, built.Config, "proxy").Settings.(xray.AutoSelectSettings)
	if want := map[string]string{"proxy@0": "10", "proxy@3": "13"}; !reflect.DeepEqual(group.Exits, want) {
		t.Errorf("exits of doors that were left out must go too: %v", group.Exits)
	}
	if want := map[string]int32{"proxy@3": 1000}; !reflect.DeepEqual(group.Penalties, want) {
		t.Errorf("penalties of doors that were left out must go too: %v", group.Penalties)
	}
}

// When no alternate can be used, the chosen door is built alone, as Android
// builds it, and not as a group of one.
func TestNoUsableAlternateLeavesTheDoorAlone(t *testing.T) {
	built, err := Build(context.Background(), Request{
		Link:       wsTLS,
		Alternates: []string{"vmess://abc", tcpReality},
		Exits:      []string{"10", "11", "12"},
		Penalties:  []int64{900, 800, 700},
		OwnDoors:   []int{1, 2},
	}, fakeResolver(nil))
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	if want := []string{"proxy"}; !reflect.DeepEqual(built.Doors, want) {
		t.Errorf("doors %v, want %v", built.Doors, want)
	}
	if len(built.Skipped) != 2 {
		t.Errorf("skipped %v", built.Skipped)
	}
	door := outbound(t, built.Config, "proxy")
	if door.Protocol != "vless" {
		t.Errorf("proxy is %s, want the door itself", door.Protocol)
	}
	if built.MoveBack != nil {
		t.Errorf("a single door has nothing to move back to: %+v", built.MoveBack)
	}
}

func TestBadLinkIsRefused(t *testing.T) {
	for _, raw := range []string{
		"",
		"vmess://abc",
		"vless://id@host:443",        // a name that does not resolve
		"vless://id@host:0?type=tcp", // no port
		"vless://id@host:443?type=h2&security=tls",      // removed from the core
		"vless://id@host:443?type=tcp&security=reality", // no public key
		"vless://id@host:443?type=quic",                 // removed from the core
		"vless://id@host:443?type=carrier-pigeon",       // unknown
		"vless://id@1.2.3.4:443?type=xhttp&extra=%7B%22downloadSettings%22%3A%7B%22tlsSettings%22%3A%7B%22masterKeyLog%22%3A%22C%3A%5C%5Cx%22%7D%7D%7D",
		"vless://id@1.2.3.4:443?type=tcp&security=tls&fm=%7B%22udp%22%3A%5B%5D%7D",
		"vless://id@1.2.3.4:443?type=tcp&security=tls&fm=%7B%22tcp%22%3A%5B%7B%22type%22%3A%22xicmp%22%7D%5D%7D",
	} {
		if _, err := Build(context.Background(), Request{Link: raw}, noLookups); !errors.Is(err, ErrNoDoor) {
			t.Errorf("%q: got %v, want ErrNoDoor", raw, err)
		}
	}
}

func TestFinalMaskDoor(t *testing.T) {
	// TlsFragment.ffSpec in lib/utils/tls_fragment.dart: a finalmask, Go's
	// own TLS and its suites.
	fm := `{"tcp":[{"type":"fragment","settings":{"packets":"tlshello","lengths":["0","104","1"],"delays":["0"],"maxSplit":"0"}},` +
		`{"type":"fragment","settings":{"packets":"1-1","lengths":["114","1"],"delays":["1"],"maxSplit":"11"}}]}`
	raw := "vless://11111111-2222-3333-4444-555555555555@198.51.100.215:443?type=ws&security=tls" +
		"&sni=cdn-11.example.com&host=cdn-11.example.com&path=%2Fws&fp=unsafe&fragment=off" +
		"&cs=TLS_AES_256_GCM_SHA384%3ATLS_AES_128_GCM_SHA256&fm=" + urlEscape(fm)
	built, err := Build(context.Background(), Request{Link: raw}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	s := outbound(t, built.Config, "proxy").StreamSettings
	if string(s.FinalMask) != fm {
		t.Errorf("finalmask %s, want the link's own; fragment=off must not add a split", s.FinalMask)
	}
	if s.TLSSettings.CipherSuites != "TLS_AES_256_GCM_SHA384:TLS_AES_128_GCM_SHA256" {
		t.Errorf("cipher suites %q", s.TLSSettings.CipherSuites)
	}
}

func TestDNSFromTheApp(t *testing.T) {
	built, err := Build(context.Background(), Request{Link: wsTLS, DNS: []string{"8.8.8.8", " 9.9.9.9", "8.8.8.8"}}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	want := []string{"8.8.8.8", "9.9.9.9"}
	if got := built.Tun.Settings.(xray.TunSettings).DNS; !reflect.DeepEqual(got, want) {
		t.Errorf("adapter DNS %v, want %v", got, want)
	}
	if got := built.Config.Routing.Rules[0].IP; !reflect.DeepEqual(got, want) {
		t.Errorf("port-53 rule %v, want %v", got, want)
	}

	if _, err := Build(context.Background(), Request{Link: wsTLS, DNS: []string{"2606:4700::1111"}}, noLookups); err == nil {
		t.Error("an IPv6 resolver must be refused: the adapter's IPv6 goes nowhere")
	}
}

// The setting that blocks adult content adds one rule, before every rule
// that sends a site somewhere, and changes the default resolver. Nothing
// else moves, so with the setting off the configuration is the one built
// without it.
func TestBlockAdult(t *testing.T) {
	for name, adapter := range map[string]AdapterSpec{"windows": Adapter, "router": RouterAdapter, "macos": MacAdapter} {
		build := func(req Request) *Built {
			t.Helper()
			req.Link, req.Alternates = wsTLS, []string{xhttpReality}
			built, err := BuildWith(context.Background(), req, noLookups, adapter)
			if err != nil {
				t.Fatalf("%s: %v", name, err)
			}
			loadStrict(t, built.Config)
			return built
		}
		off, on := build(Request{}), build(Request{BlockAdult: true})

		if got, want := on.Tun.Settings.(xray.TunSettings).DNS, []string{FamilyDNS}; !reflect.DeepEqual(got, want) {
			t.Errorf("%s: adapter DNS %v, want %v", name, got, want)
		}
		rules := on.Config.Routing.Rules
		if got, want := rules[0].IP, []string{FamilyDNS}; !reflect.DeepEqual(got, want) {
			t.Errorf("%s: port-53 rule %v, want %v", name, got, want)
		}
		at := -1
		for i, r := range rules {
			if reflect.DeepEqual(r.Domain, []string{AdultSites}) {
				if at >= 0 || r.OutboundTag != BlockTag {
					t.Errorf("%s: rule %d is %+v", name, i, r)
				}
				at = i
			}
		}
		if at < 0 {
			t.Fatalf("%s: no rule for %s", name, AdultSites)
		}
		for i, r := range rules[:at] {
			if len(r.Domain) > 0 || r.OutboundTag == DirectTag {
				t.Errorf("%s: rule %d sends a site somewhere before the block: %+v", name, i, r)
			}
		}

		// With the rule out and the resolver back, it is the other one.
		rules = append(append([]xray.Rule{}, rules[:at]...), rules[at+1:]...)
		rules[0].IP = []string{DefaultDNS}
		on.Config.Routing.Rules = rules
		tun := on.Tun.Settings.(xray.TunSettings)
		tun.DNS = []string{DefaultDNS}
		on.Tun.Settings = tun
		for part, pair := range map[string][2]any{"config": {off.Config, on.Config}, "tun": {off.Tun, on.Tun}} {
			want, _ := json.Marshal(pair[0])
			got, _ := json.Marshal(pair[1])
			if !bytes.Equal(got, want) {
				t.Errorf("%s: the setting changed more of the %s than its rule and the resolver\n%s\n%s", name, part, got, want)
			}
		}
	}
}

func TestBlockAdultKeepsTheResolversThePersonChose(t *testing.T) {
	built, err := Build(context.Background(), Request{Link: wsTLS, DNS: []string{"9.9.9.9"}, BlockAdult: true}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	if got := built.Tun.Settings.(xray.TunSettings).DNS; !reflect.DeepEqual(got, []string{"9.9.9.9"}) {
		t.Errorf("adapter DNS %v", got)
	}
	found := false
	for _, r := range built.Config.Routing.Rules {
		found = found || reflect.DeepEqual(r.Domain, []string{AdultSites})
	}
	if !found {
		t.Error("the list's rule must not depend on the resolver")
	}
}

// The app's connect call carries the setting under this name
// (lib/services/desktop_tunnel.dart).
func TestBlockAdultFromTheApp(t *testing.T) {
	var req Request
	if err := json.Unmarshal([]byte(`{"link":"x","blockAdult":true}`), &req); err != nil || !req.BlockAdult {
		t.Fatalf("%+v %v", req, err)
	}
}

func TestPingConfig(t *testing.T) {
	cfg, err := Ping(wsTLS)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, cfg)
	if len(cfg.Inbounds) != 0 || cfg.Routing != nil {
		t.Error("a door check must hold only the door")
	}
	if len(cfg.Outbounds) != 1 || cfg.Outbounds[0].Tag != "proxy" || cfg.Outbounds[0].StreamSettings.FinalMask == nil {
		t.Errorf("a check must hold the door alone, split as the tunnel splits it: %+v", cfg.Outbounds)
	}
}

func TestMemberTags(t *testing.T) {
	for i := range 5 {
		if got, ok := MemberIndex(MemberTag(i)); !ok || got != i {
			t.Errorf("MemberIndex(MemberTag(%d)) = %d, %v", i, got, ok)
		}
	}
	for _, tag := range []string{"proxy", "direct", "proxy@", "proxy@x", "proxy@-1"} {
		if _, ok := MemberIndex(tag); ok {
			t.Errorf("MemberIndex(%q) should fail", tag)
		}
	}
}

func urlEscape(s string) string {
	var b strings.Builder
	for _, c := range []byte(s) {
		if c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-' || c == '_' || c == '.' {
			b.WriteByte(c)
		} else {
			fmt.Fprintf(&b, "%%%02X", c)
		}
	}
	return b.String()
}

func TestARouterWithoutIPv6GetsAnInterfaceWithoutIPv6(t *testing.T) {
	built, err := BuildWith(context.Background(), Request{Link: wsTLS}, noLookups, RouterAdapter.WithoutIPv6())
	if err != nil {
		t.Fatal(err)
	}
	loadInbound(t, built.Tun)
	tun := built.Tun.Settings.(xray.TunSettings)
	if !reflect.DeepEqual(tun.Gateway, []string{"10.102.111.1/30"}) || !reflect.DeepEqual(tun.AutoSystemRoutingTable, []string{"0.0.0.0/1", "128.0.0.0/1"}) {
		t.Fatalf("address %v routes %v, want IPv4 only", tun.Gateway, tun.AutoSystemRoutingTable)
	}
	// The router's own adapter, and Windows', keep IPv6.
	if len(RouterAdapter.Address) != 2 || len(RouterAdapter.Routes) != 4 || len(Adapter.Routes) != 4 {
		t.Fatalf("WithoutIPv6 changed the adapter it was called on: %+v %+v", RouterAdapter, Adapter)
	}
}

// A door without TLS and without a host of its own sends its name as the HTTP
// Host, as the core does when it dials the name. The tunnel dials the looked-up
// address, so without this a CDN in front of the door would get an address.
func TestAPlainHTTPDoorKeepsItsNameAsTheHost(t *testing.T) {
	resolve := fakeResolver(map[string][]string{"cdn.example.net": {"198.51.100.30"}})
	for _, tc := range []struct {
		link, want string
	}{
		{"vless://11111111-2222-3333-4444-555555555555@cdn.example.net:80?type=ws&security=none&path=%2Fws#plain", "cdn.example.net"},
		{"vless://11111111-2222-3333-4444-555555555555@cdn.example.net:80?type=ws&security=none&host=front.example.org&path=%2Fws#own", "front.example.org"},
		// With TLS the core takes the Host from the server name, as before.
		{"vless://11111111-2222-3333-4444-555555555555@cdn.example.net:443?type=ws&security=tls&sni=front.example.org&path=%2Fws#tls", ""},
	} {
		built, err := Build(context.Background(), Request{Link: tc.link}, resolve)
		if err != nil {
			t.Fatal(err)
		}
		loadStrict(t, built.Config)
		var out xray.Outbound
		for _, o := range built.Config.Outbounds {
			if o.Tag == ProxyTag {
				out = o
			}
		}
		if got := out.Settings.(xray.VLESSSettings).Vnext[0].Address; got != "198.51.100.30" {
			t.Errorf("%s: dials %s, want the looked-up address", tc.link, got)
		}
		if got := out.StreamSettings.WSSettings.Headers["Host"]; got != tc.want {
			t.Errorf("%s: Host %q, want %q", tc.link, got, tc.want)
		}
	}
}

// The macOS tunnel carries IPv4 alone; IPv6 is refused in the routing
// table instead (engine/host_darwin.go). An IPv6 route into the utun would
// get every IPv6 connection answered with an HTTP 403, as on the router.
func TestMacAdapterCarriesIPv4Only(t *testing.T) {
	for _, list := range [][]string{MacAdapter.Address, MacAdapter.Routes} {
		for _, s := range list {
			if p := netip.MustParsePrefix(s); !p.Addr().Is4() {
				t.Errorf("MacAdapter holds IPv6 %s", s)
			}
		}
	}
	if len(MacAdapter.Routes) != 2 || MacAdapter.Address[0] != "10.102.111.1/30" {
		t.Errorf("MacAdapter = %+v, want Windows's IPv4 address and both IPv4 halves", MacAdapter)
	}
}
