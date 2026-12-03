package config

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/netip"
	"reflect"
	"strings"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// A door outbound the way the backend writes one: a VLESS door over ws and
// TLS that dials through its TLS hello splitter, with the keys the backend
// adds that the core reads the same as none.
const backendOutbound = `{
  "outbound": {
    "tag": "proxy", "protocol": "vless",
    "settings": {"vnext": [{"address": "203.0.113.7", "port": 443,
      "users": [{"id": "3f6fefec-9983-4dcc-aaae-ac7151709c67", "level": 8, "encryption": "none"}]}]},
    "streamSettings": {
      "network": "ws", "security": "tls",
      "wsSettings": {"path": "/ws", "headers": {"Host": "cdn.example.net"}},
      "tlsSettings": {"allowInsecure": false, "serverName": "cdn.example.net", "fingerprint": "chrome", "show": false},
      "sockopt": {"dialerProxy": "fragment"}
    },
    "mux": {"enabled": false, "concurrency": -1}
  },
  "helper_outbounds": [{
    "tag": "fragment", "protocol": "freedom",
    "settings": {"fragment": {"packets": "tlshello", "length": "100-200", "interval": "10-20"}},
    "streamSettings": {"network": "tcp", "sockopt": {"TcpNoDelay": true, "mark": 255}}
  }]
}`

// rawOf decodes the outbound tagged tag of c as plain JSON.
func rawOf(t *testing.T, c *xray.Config, tag string) map[string]any {
	t.Helper()
	raw, err := json.Marshal(outbound(t, c, tag))
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(raw, &m); err != nil {
		t.Fatal(err)
	}
	return m
}

// at reads a value out of decoded JSON by its keys and list indexes.
func at(v any, path ...any) any {
	for _, p := range path {
		switch k := p.(type) {
		case string:
			m, _ := v.(map[string]any)
			v = m[k]
		case int:
			l, _ := v.([]any)
			if k >= len(l) {
				return nil
			}
			v = l[k]
		}
	}
	return v
}

// edit returns backendOutbound with change applied to its decoded JSON.
func edit(t *testing.T, change func(entry map[string]any)) string {
	t.Helper()
	var entry map[string]any
	if err := json.Unmarshal([]byte(backendOutbound), &entry); err != nil {
		t.Fatal(err)
	}
	change(entry)
	raw, err := json.Marshal(entry)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func TestADoorOutboundTakesTheDoorsPlace(t *testing.T) {
	built, err := Build(context.Background(), Request{Link: wsTLS, DoorOutbounds: []string{backendOutbound}}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	if !built.DoorOutbounds || len(built.OutboundsUnused) != 0 {
		t.Fatalf("door outbounds %v, unused %v", built.DoorOutbounds, built.OutboundsUnused)
	}
	door := rawOf(t, built.Config, "proxy")
	if door["protocol"] != "vless" || at(door, "settings", "vnext", 0, "address") != "203.0.113.7" {
		t.Errorf("not the backend's outbound: %v", door)
	}
	// The splitter is the door's own finalmask, with the helper's numbers,
	// not the link's, and nothing dials through another outbound.
	mask := at(door, "streamSettings", "finalmask", "tcp", 0)
	want := map[string]any{"type": "fragment", "settings": map[string]any{"packets": "tlshello", "length": "100-200", "delay": "10-20"}}
	if !reflect.DeepEqual(mask, want) {
		t.Errorf("finalmask %v, want %v", mask, want)
	}
	if so := at(door, "streamSettings", "sockopt"); so != nil {
		t.Errorf("sockopt left: %v", so)
	}
	// Keys the core reads the same as none are left out.
	tls, _ := at(door, "streamSettings", "tlsSettings").(map[string]any)
	if _, ok := tls["show"]; ok {
		t.Errorf("show kept: %v", tls)
	}
	for _, o := range built.Config.Outbounds {
		if o.Tag == "fragment" {
			t.Error("the helper was added as an outbound")
		}
	}
}

// The app's checks, the same on every platform: an entry that fails them
// leaves the door dialled from its link.
func TestTheAppsChecksOnADoorOutbound(t *testing.T) {
	cases := map[string]string{
		"not JSON":          "not json",
		"not an object":     `["outbound"]`,
		"no outbound":       `{"helper_outbounds": []}`,
		"no tag":            `{"outbound": {"protocol": "vless"}}`,
		"blank protocol":    `{"outbound": {"tag": "proxy", "protocol": " "}}`,
		"helpers not list":  edit(t, func(e map[string]any) { e["helper_outbounds"] = map[string]any{} }),
		"helper no tag":     edit(t, func(e map[string]any) { delete(at(e, "helper_outbounds", 0).(map[string]any), "tag") }),
		"helper takes app":  edit(t, func(e map[string]any) { at(e, "helper_outbounds", 0).(map[string]any)["tag"] = "direct" }),
		"helper takes door": edit(t, func(e map[string]any) { at(e, "helper_outbounds", 0).(map[string]any)["tag"] = "proxy@3" }),
		"helpers share tag": edit(t, func(e map[string]any) {
			e["helper_outbounds"] = append(e["helper_outbounds"].([]any), at(e, "helper_outbounds", 0))
		}),
	}
	for name, entry := range cases {
		checkDialsTheLink(t, name, entry)
	}
	// An empty entry is a door without one.
	built, err := Build(context.Background(), Request{Link: wsTLS, DoorOutbounds: []string{""}}, noLookups)
	if err != nil || built.DoorOutbounds || len(built.OutboundsUnused) != 0 {
		t.Errorf("an empty entry: %v %v %v", err, built.DoorOutbounds, built.OutboundsUnused)
	}
}

func checkDialsTheLink(t *testing.T, name, entry string) {
	t.Helper()
	built, err := Build(context.Background(), Request{Link: wsTLS, DoorOutbounds: []string{entry}}, noLookups)
	if err != nil {
		t.Errorf("%s: %v", name, err)
		return
	}
	loadStrict(t, built.Config)
	if built.DoorOutbounds || built.OutboundsUnused[0] == "" {
		t.Errorf("%s: used (%v), reason %q", name, built.DoorOutbounds, built.OutboundsUnused[0])
	}
	if door := outbound(t, built.Config, "proxy"); door.Raw != nil {
		t.Errorf("%s: the link's outbound was replaced", name)
	}
	t.Logf("%s: %s", name, built.OutboundsUnused[0])
}

// The service runs as SYSTEM: what the backend's outbound may hold is a
// list, and anything off it leaves the door dialled from its link.
func TestADoorOutboundIsHeldToTheLists(t *testing.T) {
	set := func(value any, path ...string) string {
		return edit(t, func(e map[string]any) {
			m := e["outbound"].(map[string]any)
			for _, k := range path[:len(path)-1] {
				next, ok := m[k].(map[string]any)
				if !ok {
					next = map[string]any{}
					m[k] = next
				}
				m = next
			}
			m[path[len(path)-1]] = value
		})
	}
	cases := map[string]string{
		"another protocol":  set("hysteria", "protocol"),
		"a key log":         set(`C:\x`, "streamSettings", "tlsSettings", "masterKeyLog"),
		"certificate files": set([]any{map[string]any{"certificateFile": `C:\x`}}, "streamSettings", "tlsSettings", "certificates"),
		"a REALITY key log": set(`C:\x`, "streamSettings", "realitySettings", "masterKeyLog"),
		"an interface":      set("eth0", "streamSettings", "sockopt", "interface"),
		"socket options":    set([]any{map[string]any{"opt": "1"}}, "streamSettings", "sockopt", "customSockopt"),
		"an ECH socket":     set(map[string]any{"dialerProxy": "direct"}, "streamSettings", "tlsSettings", "echSockopt"),
		"insecure TLS":      set(true, "streamSettings", "tlsSettings", "allowInsecure"),
		"a proxy chain":     set(map[string]any{"tag": "direct"}, "proxySettings"),
		"a source address":  set("192.0.2.1", "sendThrough"),
		"another transport": set(map[string]any{"auth": "x"}, "streamSettings", "hysteriaSettings"),
		"a raw socket mask": set(map[string]any{"udp": []any{map[string]any{"type": "xicmp"}}}, "streamSettings", "finalmask"),
		"a download key log": set(map[string]any{"downloadSettings": map[string]any{"tlsSettings": map[string]any{"masterKeyLog": "x"}}},
			"streamSettings", "xhttpSettings", "extra"),
		"a reverse proxy": set(map[string]any{"tag": "r"}, "settings", "reverse"),
		"no splitter":     set("other", "streamSettings", "sockopt", "dialerProxy"),
		"mask and split":  set(map[string]any{"tcp": []any{map[string]any{"type": "fragment", "settings": map[string]any{"packets": "tlshello"}}}}, "streamSettings", "finalmask"),
		"no server":       set(map[string]any{}, "settings"),
		"a helper that redirects": edit(t, func(e map[string]any) {
			at(e, "helper_outbounds", 0, "settings").(map[string]any)["redirect"] = "192.0.2.1:53"
		}),
		"a helper of another protocol": edit(t, func(e map[string]any) {
			at(e, "helper_outbounds", 0).(map[string]any)["protocol"] = "vless"
		}),
		"a helper on udp": edit(t, func(e map[string]any) {
			at(e, "helper_outbounds", 0, "streamSettings").(map[string]any)["network"] = "kcp"
		}),
	}
	for name, entry := range cases {
		checkDialsTheLink(t, name, entry)
	}
}

// The pinned core refuses mKCP's header and seed, even empty ones. A backend
// outbound that has either is refused, so the door is dialled from its link,
// which writes them as finalmask masks. One without them, as the backend
// writes it, is used.
func TestAKCPDoorOutbound(t *testing.T) {
	kcp := func(settings map[string]any) string {
		return edit(t, func(e map[string]any) {
			delete(e, "helper_outbounds")
			e["outbound"].(map[string]any)["streamSettings"] = map[string]any{
				"network": "kcp", "security": "none", "kcpSettings": settings,
			}
		})
	}
	const kcpLink = "vless://3f6fefec-9983-4dcc-aaae-ac7151709c67@203.0.113.7:4000?type=kcp&encryption=none&headerType=wechat-video&seed=s33d#kcp"

	asBackend := kcp(map[string]any{
		"mtu": 1350, "tti": 50, "uplinkCapacity": 12, "downlinkCapacity": 100,
		"congestion": false, "readBufferSize": 1, "writeBufferSize": 1,
	})
	built, err := Build(context.Background(), Request{Link: kcpLink, DoorOutbounds: []string{asBackend}}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	if !built.DoorOutbounds {
		t.Fatalf("not used: %v", built.OutboundsUnused)
	}
	door := rawOf(t, built.Config, "proxy")
	want := map[string]any{"mtu": 1350.0, "tti": 50.0, "uplinkCapacity": 12.0, "downlinkCapacity": 100.0}
	if got := at(door, "streamSettings", "kcpSettings"); !reflect.DeepEqual(got, want) {
		t.Errorf("kcpSettings %v, want %v", got, want)
	}
	if fm := at(door, "streamSettings", "finalmask"); fm != nil {
		t.Errorf("finalmask %v added to the backend's outbound", fm)
	}

	cases := map[string]map[string]any{
		"a header":         {"header": map[string]any{"type": "wechat-video"}},
		"a header of none": {"header": map[string]any{"type": "none"}},
		"an empty header":  {"header": map[string]any{}},
		"a null header":    {"header": nil},
		"a seed":           {"seed": "s33d"},
		"an empty seed":    {"seed": ""},
	}
	for name, settings := range cases {
		built, err := Build(context.Background(), Request{Link: kcpLink, DoorOutbounds: []string{kcp(settings)}}, noLookups)
		if err != nil {
			t.Errorf("%s: %v", name, err)
			continue
		}
		loadStrict(t, built.Config)
		if built.DoorOutbounds || !strings.Contains(built.OutboundsUnused[0], "kcpSettings") {
			t.Errorf("%s: used (%v), reason %q", name, built.DoorOutbounds, built.OutboundsUnused[0])
			continue
		}
		door := outbound(t, built.Config, "proxy")
		if door.Raw != nil || door.StreamSettings == nil {
			t.Fatalf("%s: the link's outbound was replaced", name)
		}
		if got, want := string(door.StreamSettings.FinalMask),
			`{"udp":[{"settings":{"value":"s33d"},"type":"mkcp-legacy"},{"settings":{"header":"wechat"},"type":"mkcp-legacy"}]}`; got != want {
			t.Errorf("%s: the link's finalmask %s, want %s", name, got, want)
		}
	}
}

// A server the backend names by a host is looked up as a link's is, and
// the name stays where the core would have taken it from the address.
func TestADoorOutboundNamingAHost(t *testing.T) {
	resolve := fakeResolver(map[string][]string{"door.example.net": {"2001:db8::80", "192.0.2.80"}})
	named := edit(t, func(e map[string]any) {
		at(e, "outbound", "settings", "vnext", 0).(map[string]any)["address"] = "door.example.net"
		delete(at(e, "outbound", "streamSettings", "tlsSettings").(map[string]any), "serverName")
	})
	built, err := Build(context.Background(), Request{Link: wsTLS, DoorOutbounds: []string{named}}, resolve)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	door := rawOf(t, built.Config, "proxy")
	if got := at(door, "settings", "vnext", 0, "address"); got != "192.0.2.80" {
		t.Errorf("address %v", got)
	}
	if got := at(door, "streamSettings", "tlsSettings", "serverName"); got != "door.example.net" {
		t.Errorf("server name %v", got)
	}

	plain := edit(t, func(e map[string]any) {
		at(e, "outbound", "settings", "vnext", 0).(map[string]any)["address"] = "door.example.net"
		stream := at(e, "outbound", "streamSettings").(map[string]any)
		stream["security"] = "none"
		delete(stream, "tlsSettings")
		delete(stream["wsSettings"].(map[string]any), "headers")
	})
	built, err = Build(context.Background(), Request{Link: wsTLS, DoorOutbounds: []string{plain}}, resolve)
	if err != nil {
		t.Fatal(err)
	}
	if got := at(rawOf(t, built.Config, "proxy"), "streamSettings", "wsSettings", "host"); got != "door.example.net" {
		t.Errorf("ws host %v", got)
	}

	// A name that does not resolve leaves the door dialled from its link.
	built, err = Build(context.Background(), Request{Link: wsTLS, DoorOutbounds: []string{named}}, fakeResolver(nil))
	if err != nil {
		t.Fatal(err)
	}
	if built.DoorOutbounds || !strings.Contains(built.OutboundsUnused[0], "resolve") {
		t.Errorf("used %v, reason %q", built.DoorOutbounds, built.OutboundsUnused[0])
	}
}

// As on Android, a door may dial through a splitter an earlier door
// brought, and the group's doors keep their places when the first door's
// outbound comes from the backend.
func TestADoorOutboundInAGroup(t *testing.T) {
	withoutHelper := edit(t, func(e map[string]any) { delete(e, "helper_outbounds") })
	built, err := Build(context.Background(), Request{
		Link:          wsTLS,
		Alternates:    []string{xhttpReality},
		DoorOutbounds: []string{backendOutbound, withoutHelper},
	}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	if want := []string{"proxy@0", "proxy@1"}; !reflect.DeepEqual(built.Doors, want) {
		t.Fatalf("doors %v", built.Doors)
	}
	for _, tag := range built.Doors {
		door := rawOf(t, built.Config, tag)
		if door["tag"] != tag || at(door, "streamSettings", "finalmask", "tcp", 0, "settings", "length") != "100-200" {
			t.Errorf("%s: %v", tag, door)
		}
	}

	// When no alternate can be used, the door is tagged as the one door,
	// inside the backend's JSON too.
	built, err = Build(context.Background(), Request{
		Link:          wsTLS,
		Alternates:    []string{"vmess://abc"},
		DoorOutbounds: []string{backendOutbound},
	}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	if door := rawOf(t, built.Config, "proxy"); door["tag"] != "proxy" || door["protocol"] != "vless" {
		t.Errorf("one door: %v", door)
	}
}

// The doors of a group split the TLS hello with the numbers of the first
// door that brings a splitter, as on Android, where they all dial through
// one splitter outbound per tag (TlsFragment.applyTo, DoorOutbounds.stage).
func TestTheFirstSplitDecidesForTheGroup(t *testing.T) {
	numbers := func(length, delay string) map[string]any {
		return map[string]any{"packets": "tlshello", "length": length, "delay": delay}
	}
	other := strings.Replace(strings.Replace(wsTLS, "198.51.100.215", "198.51.100.216", 1),
		"fragment=tlshello,10-20,1-2", "fragment=tlshello,200-400,5-6", 1)
	fm := `{"tcp":[{"type":"fragment","settings":{"delay":"3-4","length":"7-8","packets":"tlshello"}}]}`
	withFM := strings.Replace(wsTLS, "fragment=tlshello,10-20,1-2", "fragment=tlshello,10-20,1-2&fm="+urlEscape(fm), 1)
	noSplit := edit(t, func(e map[string]any) {
		delete(e, "helper_outbounds")
		delete(at(e, "outbound", "streamSettings").(map[string]any), "sockopt")
	})
	cases := []struct {
		name string
		req  Request
		want map[string]any
	}{
		{"two links", Request{Link: wsTLS, Alternates: []string{other}},
			map[string]any{"proxy@0": numbers("10-20", "1-2"), "proxy@1": numbers("10-20", "1-2")}},
		{"REALITY first", Request{Link: xhttpReality, Alternates: []string{other, wsTLS}},
			map[string]any{"proxy@0": nil, "proxy@1": numbers("200-400", "5-6"), "proxy@2": numbers("200-400", "5-6")}},
		{"a helper first", Request{Link: wsTLS, Alternates: []string{other}, DoorOutbounds: []string{backendOutbound}},
			map[string]any{"proxy@0": numbers("100-200", "10-20"), "proxy@1": numbers("100-200", "10-20")}},
		{"a link first", Request{Link: wsTLS, Alternates: []string{other}, DoorOutbounds: []string{"", backendOutbound}},
			map[string]any{"proxy@0": numbers("10-20", "1-2"), "proxy@1": numbers("10-20", "1-2")}},
		// The backend's outbound takes the place of its link's split.
		{"a backend outbound without a split", Request{Link: wsTLS, Alternates: []string{other}, DoorOutbounds: []string{noSplit}},
			map[string]any{"proxy@0": nil, "proxy@1": numbers("200-400", "5-6")}},
		// A link's own fm cuts the hello its own way and is no splitter.
		{"a link's own fm", Request{Link: withFM, Alternates: []string{other}},
			map[string]any{"proxy@0": numbers("7-8", "3-4"), "proxy@1": numbers("200-400", "5-6")}},
	}
	for _, c := range cases {
		built, err := Build(context.Background(), c.req, noLookups)
		if err != nil {
			t.Errorf("%s: %v", c.name, err)
			continue
		}
		loadStrict(t, built.Config)
		for tag, want := range c.want {
			got := at(rawOf(t, built.Config, tag), "streamSettings", "finalmask", "tcp", 0, "settings")
			if want == nil && got != nil || want != nil && !reflect.DeepEqual(got, want) {
				t.Errorf("%s: %s splits with %v, want %v", c.name, tag, got, want)
			}
		}
	}
}

// A door dialled with the backend's outbound needs no answer for its link's
// name, as on Android, which dials that outbound however the link's name
// resolves. The link is still read, and its name is looked up when the link
// is dialled.
func TestADoorOutboundNeedsNoLookupOfItsLink(t *testing.T) {
	named := strings.Replace(wsTLS, "198.51.100.215", "door.example.net", 1)
	var asked []string
	resolve := func(_ context.Context, host string) ([]netip.Addr, error) {
		asked = append(asked, host)
		return nil, errors.New("no such host")
	}

	built, err := Build(context.Background(), Request{Link: named, DoorOutbounds: []string{backendOutbound}}, resolve)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	if !built.DoorOutbounds || len(asked) != 0 {
		t.Errorf("used %v, looked up %v", built.DoorOutbounds, asked)
	}
	if got := at(rawOf(t, built.Config, "proxy"), "settings", "vnext", 0, "address"); got != "203.0.113.7" {
		t.Errorf("address %v", got)
	}

	// A standby door the same way.
	built, err = Build(context.Background(), Request{
		Link: wsTLS, Alternates: []string{named}, DoorOutbounds: []string{"", backendOutbound},
	}, resolve)
	if err != nil {
		t.Fatal(err)
	}
	if want := []string{"proxy@0", "proxy@1"}; !reflect.DeepEqual(built.Doors, want) || len(asked) != 0 {
		t.Errorf("doors %v, looked up %v", built.Doors, asked)
	}

	// When the backend's outbound cannot be used, the link is dialled and
	// its name must resolve. Both reasons are given.
	refused := edit(t, func(e map[string]any) { e["outbound"].(map[string]any)["protocol"] = "hysteria" })
	_, err = Build(context.Background(), Request{Link: named, DoorOutbounds: []string{refused}}, resolve)
	if !errors.Is(err, ErrNoDoor) || !strings.Contains(fmt.Sprint(err), "resolve door.example.net") || !strings.Contains(fmt.Sprint(err), "hysteria") {
		t.Errorf("the chosen door: %v", err)
	}
	built, err = Build(context.Background(), Request{
		Link: wsTLS, Alternates: []string{named}, DoorOutbounds: []string{"", refused},
	}, resolve)
	if err != nil {
		t.Fatal(err)
	}
	if why := built.Skipped[1]; !strings.Contains(why, "resolve door.example.net") || !strings.Contains(why, "hysteria") {
		t.Errorf("skipped %v", built.Skipped)
	}
	if len(built.OutboundsUnused) != 0 {
		t.Errorf("a door left out is listed as dialled from its link: %v", built.OutboundsUnused)
	}

	// A name that does not resolve is asked once, though the backend's
	// outbound and the link both name it.
	asked = nil
	sameName := edit(t, func(e map[string]any) {
		at(e, "outbound", "settings", "vnext", 0).(map[string]any)["address"] = "door.example.net"
	})
	if _, err := Build(context.Background(), Request{Link: named, DoorOutbounds: []string{sameName}}, resolve); !errors.Is(err, ErrNoDoor) {
		t.Errorf("got %v, want ErrNoDoor", err)
	}
	if want := []string{"door.example.net"}; !reflect.DeepEqual(asked, want) {
		t.Errorf("looked up %v, want %v", asked, want)
	}

	// A link that cannot be read is refused, whatever its outbound.
	if _, err := Build(context.Background(), Request{Link: "vmess://abc", DoorOutbounds: []string{backendOutbound}}, resolve); !errors.Is(err, ErrNoDoor) {
		t.Errorf("an unreadable link: %v", err)
	}
}

// Behind a community link, every door that is not ours ranks last, or keeps
// a larger penalty of its own; ours keep the backend's.
func TestOwnDoorsRankFirst(t *testing.T) {
	links := []string{
		strings.Replace(wsTLS, "198.51.100.215", "198.51.100.1", 1),
		strings.Replace(wsTLS, "198.51.100.215", "198.51.100.2", 1),
		strings.Replace(wsTLS, "198.51.100.215", "198.51.100.3", 1),
	}
	req := Request{
		Link: wsTLS, Alternates: links,
		Penalties: []int64{0, 40_000, 900, 0}, OwnDoors: []int{2, 3}, MoveBackEverySec: 120,
	}
	built, err := Build(context.Background(), req, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	group := outbound(t, built.Config, "proxy").Settings.(xray.AutoSelectSettings)
	want := map[string]int32{"proxy@0": OwnFirstPenalty, "proxy@1": 40_000, "proxy@2": 900}
	if !reflect.DeepEqual(group.Penalties, want) {
		t.Errorf("penalties %v, want %v", group.Penalties, want)
	}
	if want := (&MoveBack{Own: []int{2, 3}, EveryS: 120}); !reflect.DeepEqual(built.MoveBack, want) {
		t.Errorf("move back %+v, want %+v", built.MoveBack, want)
	}

	// An interval under the floor only counts the moves back.
	req.MoveBackEverySec = 10
	if built, _ = Build(context.Background(), req, noLookups); built.MoveBack == nil || built.MoveBack.EveryS != 0 {
		t.Errorf("move back %+v", built.MoveBack)
	}

	// An interval too long for the tunnel's timer is cut to the longest.
	// 9_223_372_037 seconds is the first whose nanoseconds overflow an int64.
	// A 32-bit int (the router's mips and armv7 builds) cannot hold it, so
	// there the test uses the largest int, which is MaxMoveBackEvery.
	req.MoveBackEverySec = min(9_223_372_037, math.MaxInt)
	if built, _ = Build(context.Background(), req, noLookups); built.MoveBack == nil || built.MoveBack.EveryS != MaxMoveBackEvery {
		t.Errorf("move back %+v", built.MoveBack)
	}

	// Positions that are not a standby door in the group are not ours.
	req.OwnDoors = []int{0, -1, 9}
	built, err = Build(context.Background(), req, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	group = outbound(t, built.Config, "proxy").Settings.(xray.AutoSelectSettings)
	if want := map[string]int32{"proxy@1": 40_000, "proxy@2": 900}; !reflect.DeepEqual(group.Penalties, want) || built.MoveBack != nil {
		t.Errorf("penalties %v, move back %+v", group.Penalties, built.MoveBack)
	}
}
