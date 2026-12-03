package config

import (
	"context"
	"encoding/json"
	"errors"
	"reflect"
	"strings"
	"testing"
)

// A variant test's config (PingConfig): the backend's
// {"outbounds": [outbound, helpers...], "log": {...}}, held to the lists a
// door's outbound is held to.

// variantConfig is backendOutbound as the backend writes a variant test's
// config: the outbound first, then its helper, and the log setting.
func variantConfig(t *testing.T, change func(c map[string]any)) string {
	t.Helper()
	var entry map[string]any
	if err := json.Unmarshal([]byte(backendOutbound), &entry); err != nil {
		t.Fatal(err)
	}
	c := map[string]any{
		"outbounds": append([]any{entry["outbound"]}, entry["helper_outbounds"].([]any)...),
		"log":       map[string]any{"loglevel": "none"},
	}
	if change != nil {
		change(c)
	}
	raw, err := json.Marshal(c)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func TestAConfigCheckIsTheDoorCheckOfItsFirstOutbound(t *testing.T) {
	check, err := PingConfig(context.Background(), variantConfig(t, nil), "", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, check.Config)
	door, err := PingDoor(context.Background(), backendOutbound, "", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(rawOf(t, check.Config, ProxyTag), rawOf(t, door.Config, ProxyTag)) {
		t.Errorf("the config's check differs from the door check of the same outbound:\n%v\n%v",
			rawOf(t, check.Config, ProxyTag), rawOf(t, door.Config, ProxyTag))
	}
	if n := len(check.Config.Outbounds); n != 1 {
		t.Errorf("%d outbounds, want the first alone", n)
	}
	if check.Config.Log == nil || check.Config.Log.LogLevel != "none" {
		t.Errorf("log %+v, want the check's own", check.Config.Log)
	}
	if check.Host != "203.0.113.7" || check.Port != 443 {
		t.Errorf("plain connection to %s:%d", check.Host, check.Port)
	}

	// A config with no helper and no log, and a first outbound under
	// another tag, is checked under the tag proxy.
	alone := variantConfig(t, func(c map[string]any) {
		out := c["outbounds"].([]any)[0].(map[string]any)
		out["tag"] = "test"
		delete(out["streamSettings"].(map[string]any), "sockopt")
		c["outbounds"] = []any{out}
		delete(c, "log")
	})
	check, err = PingConfig(context.Background(), alone, "", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, check.Config)
	if got := rawOf(t, check.Config, ProxyTag)["tag"]; got != ProxyTag {
		t.Errorf("tag %v", got)
	}
}

// The app's split goes in when the config dials through "fragment" and
// brings no splitter under that tag, as for a door check.
func TestAConfigCheckTakesTheAppsSplitWhenTheConfigBringsNone(t *testing.T) {
	ctx := context.Background()
	noHelper := variantConfig(t, func(c map[string]any) { c["outbounds"] = c["outbounds"].([]any)[:1] })
	if _, err := PingConfig(ctx, noHelper, "", noLookups); err == nil {
		t.Error("an outbound that dials through a splitter nobody brings was used")
	}
	check, err := PingConfig(ctx, noHelper, "tlshello,10-20,1-2", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	if got := at(rawOf(t, check.Config, ProxyTag), "streamSettings", "finalmask", "tcp", 0, "settings", "length"); got != "10-20" {
		t.Errorf("length %v, want the app's 10-20", got)
	}
	check, err = PingConfig(ctx, variantConfig(t, nil), "tlshello,10-20,1-2", noLookups)
	if err != nil {
		t.Fatal(err)
	}
	if got := at(rawOf(t, check.Config, ProxyTag), "streamSettings", "finalmask", "tcp", 0, "settings", "length"); got != "100-200" {
		t.Errorf("length %v, want the config's own 100-200", got)
	}
}

// What a door outbound may not hold, a variant test's config may not
// either, and a config holds nothing besides its outbounds and log.
func TestAConfigCheckRefusesWhatADoorCheckRefuses(t *testing.T) {
	first := func(change func(o map[string]any)) string {
		return variantConfig(t, func(c map[string]any) { change(c["outbounds"].([]any)[0].(map[string]any)) })
	}
	cases := map[string]string{
		"empty":        "",
		"not JSON":     "not json",
		"a list":       "[]",
		"two values":   variantConfig(t, nil) + " {}",
		"no outbounds": `{"log": {"loglevel": "none"}}`,
		"none":         `{"outbounds": []}`,
		"not a list":   `{"outbounds": {}}`,
		"not objects":  `{"outbounds": ["proxy"]}`,
		"inbounds":     variantConfig(t, func(c map[string]any) { c["inbounds"] = []any{} }),
		"routing":      variantConfig(t, func(c map[string]any) { c["routing"] = map[string]any{} }),
		"dns":          variantConfig(t, func(c map[string]any) { c["dns"] = map[string]any{} }),
		"no tag":       first(func(o map[string]any) { delete(o, "tag") }),
		"wireguard":    first(func(o map[string]any) { o["protocol"] = "wireguard" }),
		"hysteria":     first(func(o map[string]any) { o["protocol"] = "hysteria" }),
		"freedom":      first(func(o map[string]any) { o["protocol"] = "freedom" }),
		"socks":        first(func(o map[string]any) { o["protocol"] = "socks" }),
		"insecure": first(func(o map[string]any) {
			at(o, "streamSettings", "tlsSettings").(map[string]any)["allowInsecure"] = true
		}),
		"key log": first(func(o map[string]any) {
			at(o, "streamSettings", "tlsSettings").(map[string]any)["masterKeyLog"] = "/tmp/keys"
		}),
		"interface": first(func(o map[string]any) {
			at(o, "streamSettings", "sockopt").(map[string]any)["interface"] = "en0"
		}),
		"send through": first(func(o map[string]any) { o["sendThrough"] = "192.0.2.1" }),
		"helper": variantConfig(t, func(c map[string]any) {
			c["outbounds"].([]any)[1].(map[string]any)["protocol"] = "vless"
		}),
		"helper tag": variantConfig(t, func(c map[string]any) {
			c["outbounds"].([]any)[1].(map[string]any)["tag"] = ProxyTag
		}),
		"two helpers": variantConfig(t, func(c map[string]any) {
			c["outbounds"] = append(c["outbounds"].([]any), c["outbounds"].([]any)[1])
		}),
	}
	for name, raw := range cases {
		check, err := PingConfig(context.Background(), raw, "tlshello,10-20,1-2", noLookups)
		if err == nil {
			t.Errorf("%s: used %v", name, check.Config.Outbounds)
			continue
		}
		var lookup *LookupError
		if errors.As(err, &lookup) {
			t.Errorf("%s: refused as a lookup: %v", name, err)
		}
	}
}

// A server named by a host is looked up and dialled at its address. A name
// that does not resolve is a *LookupError, which the check reads as a
// failed check rather than a config it cannot use.
func TestAConfigCheckLooksUpItsServer(t *testing.T) {
	named := variantConfig(t, func(c map[string]any) {
		out := c["outbounds"].([]any)[0].(map[string]any)
		at(out, "settings", "vnext", 0).(map[string]any)["address"] = "door.example.net"
		delete(at(out, "streamSettings", "tlsSettings").(map[string]any), "serverName")
	})
	resolve := fakeResolver(map[string][]string{"door.example.net": {"192.0.2.80"}})
	check, err := PingConfig(context.Background(), named, "", resolve)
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

	_, err = PingConfig(context.Background(), named, "", fakeResolver(nil))
	var lookup *LookupError
	if !errors.As(err, &lookup) {
		t.Fatalf("%v, want a *LookupError", err)
	}
	if strings.Contains(err.Error(), "door.example.net") {
		t.Errorf("the error names the host: %v", err)
	}
	// A config the lists refuse is refused before any lookup.
	refusedNamed := strings.Replace(named, `"protocol":"vless"`, `"protocol":"socks"`, 1)
	if _, err := PingConfig(context.Background(), refusedNamed, "", fakeResolver(nil)); err == nil || errors.As(err, &lookup) {
		t.Errorf("%v, want a refusal that is no lookup", err)
	}
}
