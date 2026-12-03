package config

import (
	"context"
	"reflect"
	"strings"
	"testing"
)

// A door check of a door with the backend's outbound (PingDoor): the
// outbound alone, tagged proxy, without mux, as Android's check runs it.

func TestADoorCheckDialsTheBackendsOutbound(t *testing.T) {
	check, err := PingDoor(context.Background(), backendOutbound, "", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, check.Config)
	if n := len(check.Config.Outbounds); n != 1 {
		t.Fatalf("%d outbounds, want the door alone", n)
	}
	door := rawOf(t, check.Config, ProxyTag)
	if door["protocol"] != "vless" || at(door, "settings", "vnext", 0, "address") != "203.0.113.7" {
		t.Errorf("not the backend's outbound: %v", door)
	}
	if _, ok := door["mux"]; ok {
		t.Errorf("mux kept: %v", door["mux"])
	}
	// The door's own helper splits its hello, inside its own stream, as in
	// the tunnel.
	mask := at(door, "streamSettings", "finalmask", "tcp", 0)
	want := map[string]any{"type": "fragment", "settings": map[string]any{"packets": "tlshello", "length": "100-200", "delay": "10-20"}}
	if !reflect.DeepEqual(mask, want) {
		t.Errorf("finalmask %v, want %v", mask, want)
	}
	if check.Host != "203.0.113.7" || check.Port != 443 {
		t.Errorf("plain connection to %s:%d, want the outbound's server", check.Host, check.Port)
	}
}

// The app sends its split with every check. On Android it goes into every
// check's configuration under the tag "fragment", so an outbound that dials
// through that tag and brings no splitter of its own dials through the
// app's.
func TestADoorCheckTakesTheAppsSplitWhenTheDoorBringsNone(t *testing.T) {
	ctx := context.Background()
	noHelper := edit(t, func(e map[string]any) { delete(e, "helper_outbounds") })

	if _, err := PingDoor(ctx, noHelper, "", noLookups); err == nil || !strings.Contains(err.Error(), `"fragment"`) {
		t.Errorf("no split to dial through: %v, want a refusal that names the splitter", err)
	}

	check, err := PingDoor(ctx, noHelper, "tlshello,10-20,1-2", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, check.Config)
	mask := at(rawOf(t, check.Config, ProxyTag), "streamSettings", "finalmask", "tcp", 0)
	want := map[string]any{"type": "fragment", "settings": map[string]any{"packets": "tlshello", "length": "10-20", "delay": "1-2"}}
	if !reflect.DeepEqual(mask, want) {
		t.Errorf("finalmask %v, want the app's split %v", mask, want)
	}

	// The door's own splitter comes first, as on Android, where the app's
	// is added only when no outbound has the tag yet.
	check, err = PingDoor(ctx, backendOutbound, "tlshello,10-20,1-2", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	if got := at(rawOf(t, check.Config, ProxyTag), "streamSettings", "finalmask", "tcp", 0, "settings", "length"); got != "100-200" {
		t.Errorf("length %v, want the door's own 100-200", got)
	}

	// A split the core would refuse is no split, as for a link.
	if _, err := PingDoor(ctx, noHelper, "tlshello,0-20,1-2", noLookups); err == nil {
		t.Error("a split with a length of 0 was used")
	}

	// An outbound that dials through no splitter is not split.
	whole := edit(t, func(e map[string]any) {
		delete(e, "helper_outbounds")
		delete(at(e, "outbound", "streamSettings").(map[string]any), "sockopt")
	})
	check, err = PingDoor(ctx, whole, "tlshello,10-20,1-2", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	if mask := at(rawOf(t, check.Config, ProxyTag), "streamSettings", "finalmask"); mask != nil {
		t.Errorf("split an outbound that asks for none: %v", mask)
	}
}

// What the tunnel would not dial with, the check does not either, so the
// check then dials the link as the tunnel does.
func TestADoorCheckRefusesWhatTheTunnelRefuses(t *testing.T) {
	cases := map[string]string{
		"empty":    "",
		"not JSON": "not json",
		"protocol": edit(t, func(e map[string]any) { at(e, "outbound").(map[string]any)["protocol"] = "socks" }),
		"key": edit(t, func(e map[string]any) {
			at(e, "outbound", "streamSettings", "tlsSettings").(map[string]any)["masterKeyLog"] = "/tmp/keys"
		}),
		"helper": edit(t, func(e map[string]any) { at(e, "helper_outbounds", 0).(map[string]any)["protocol"] = "vless" }),
	}
	for name, entry := range cases {
		if check, err := PingDoor(context.Background(), entry, "tlshello,10-20,1-2", noLookups); err == nil {
			t.Errorf("%s: used %v", name, check.Config.Outbounds)
		}
	}
}

func TestADoorCheckLooksUpItsServer(t *testing.T) {
	named := edit(t, func(e map[string]any) {
		at(e, "outbound", "settings", "vnext", 0).(map[string]any)["address"] = "door.example.net"
		delete(at(e, "outbound", "streamSettings", "tlsSettings").(map[string]any), "serverName")
	})
	resolve := fakeResolver(map[string][]string{"door.example.net": {"2001:db8::80", "192.0.2.80"}})
	check, err := PingDoor(context.Background(), named, "", resolve)
	if err != nil {
		t.Fatal(err)
	}
	door := rawOf(t, check.Config, ProxyTag)
	if got := at(door, "settings", "vnext", 0, "address"); got != "192.0.2.80" {
		t.Errorf("address %v", got)
	}
	if got := at(door, "streamSettings", "tlsSettings", "serverName"); got != "door.example.net" {
		t.Errorf("server name %v", got)
	}
	if check.Host != "192.0.2.80" {
		t.Errorf("plain connection to %s, want the looked-up address", check.Host)
	}

	if _, err := PingDoor(context.Background(), named, "", fakeResolver(nil)); err == nil {
		t.Error("a name that does not resolve was dialled")
	}
}
