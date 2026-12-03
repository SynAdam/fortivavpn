package config

// Door outbounds: the backend's own outbound for a door, sent with the
// connect as Request.DoorOutbounds (variant loop contract v2, section 2).
// With one, the backend can change how a door is dialled without an app
// release. The tunnel dials a door that has a usable one with it, under the
// door's tag, and every other door from its link. The link stays what the
// app shows and keeps.
//
// The app's checks come first, the same on every platform
// (lib/data/models/door_outbound.dart): the entry is a JSON object, the
// outbound has a tag and a protocol, and each helper has both, a tag of its
// own and none of the app's tags. A door whose entry fails them is dialled
// from its link.
//
// The service runs as SYSTEM and any local program can reach its pipe, so
// the outbound is then held to lists of its own before the core sees it:
//
//   - The protocol is one Fortiva serves: vless, vmess, trojan or
//     shadowsocks.
//   - Every key is on the list for its place (outboundKeys below). A key
//     that names a file (TLS key logs, certificates), opens raw sockets
//     (finalmask masks other than the TCP fragment) or binds to an
//     interface is not on it. A key off the list is refused unless it is
//     empty, and an empty one is left out, because the core reads its
//     configuration strictly here. mKCP's header and seed are refused even
//     when empty, because the core refuses them that way too (kcpKeys).
//   - Each helper is a TLS hello splitter: a freedom outbound with a
//     fragment setting and nothing else. The door that dials through one
//     (sockopt.dialerProxy) gets the same split inside its own stream as a
//     finalmask fragment mask, as a link's fragment parameter does
//     (see the package comment for why nothing here dials through another
//     outbound). The numbers are those of the first door in the group that
//     brings a splitter under that tag, as on Android, where the doors share
//     one splitter outbound per tag (DoorOutbounds.stage).
//   - A server named by a host is looked up now and its address written in,
//     as for a link. The name stays the TLS server name, or the HTTP host
//     without TLS, where the outbound names none.
//
// A config the core will not start with the backend's outbounds is started
// again from the links (engine.run).

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"strings"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// doorProtocols are the protocols a backend outbound may dial with.
var doorProtocols = map[string]bool{"vless": true, "vmess": true, "trojan": true, "shadowsocks": true}

// reservedTag reports whether tag is one of the app's own outbound tags,
// which a helper may not take: under one it would stand in for a door, or
// for the direct, block or DNS outbound. The same list as the app's.
func reservedTag(tag string) bool {
	return tag == ProxyTag || strings.HasPrefix(tag, ProxyTag+"@") ||
		tag == DirectTag || tag == BlockTag || tag == "dns-out"
}

// shape is what one value of a backend outbound may hold. A nil *shape is a
// plain value: a string, a number, a boolean, null, or a list of those.
type shape struct {
	// keys makes the value an object that may hold only these keys.
	keys map[string]*shape
	// list makes it a list of such objects.
	list bool
	// free makes it an object with keys of any name and plain values, such
	// as HTTP headers.
	free bool
	// notTrue is a plain value that may not be true.
	notTrue bool
	// dropped is a key that is left out whatever it holds: the pinned core
	// has no such setting, or it does nothing on these platforms.
	dropped bool
	// removed is a key the pinned core refuses whatever it holds, even when
	// it is empty, so an outbound that has it is refused.
	removed bool
}

func object(keys map[string]*shape) *shape  { return &shape{keys: keys} }
func objects(keys map[string]*shape) *shape { return &shape{keys: keys, list: true} }

var (
	freeObject = &shape{free: true}
	notTrue    = &shape{notTrue: true}
	dropped    = &shape{dropped: true}
	removed    = &shape{removed: true}
)

var (
	tlsKeys = map[string]*shape{
		"serverName": nil, "alpn": nil, "fingerprint": nil, "allowInsecure": notTrue,
		"echConfigList": nil, "cipherSuites": nil, "minVersion": nil, "maxVersion": nil,
		"curvePreferences": nil, "pinnedPeerCertSha256": nil, "verifyPeerCertByName": nil,
		"enableSessionResumption": nil,
	}
	realityKeys = map[string]*shape{
		"serverName": nil, "fingerprint": nil, "publicKey": nil, "password": nil,
		"shortId": nil, "spiderX": nil, "mldsa65Verify": nil,
	}
	tcpKeys = map[string]*shape{
		"header": object(map[string]*shape{
			"type": nil,
			"request": object(map[string]*shape{
				"version": nil, "method": nil, "path": nil, "headers": freeObject,
			}),
			"response": object(map[string]*shape{
				"version": nil, "status": nil, "reason": nil, "headers": freeObject,
			}),
		}),
	}
	// kcpKeys: the pinned core no longer reads congestion or the buffer
	// sizes, which the backend still writes. It refuses a header or a seed,
	// even an empty one (KCPConfig.Build). A link's header and seed become
	// finalmask masks (link.kcpMasks). A backend outbound that has either is
	// refused instead, so the door is dialled from its link and gets those
	// masks. The backend writes neither (xray_outbound.py).
	kcpKeys = map[string]*shape{
		"mtu": nil, "tti": nil, "uplinkCapacity": nil, "downlinkCapacity": nil,
		"cwndMultiplier": nil, "maxSendingWindow": nil,
		"congestion": dropped, "readBufferSize": dropped, "writeBufferSize": dropped,
		"header": removed, "seed": removed,
	}
	wsKeys          = map[string]*shape{"path": nil, "host": nil, "headers": freeObject, "heartbeatPeriod": nil}
	httpUpgradeKeys = map[string]*shape{"path": nil, "host": nil, "headers": freeObject}
	grpcKeys        = map[string]*shape{
		"serviceName": nil, "authority": nil, "multiMode": nil, "idle_timeout": nil,
		"health_check_timeout": nil, "permit_without_stream": nil,
		"initial_windows_size": nil, "user_agent": nil,
	}
	// sockoptKeys: dialerProxy is taken out before these are checked (see
	// split). TcpNoDelay is no setting of the pinned core, and a socket mark
	// does nothing on Windows or macOS and would steer the router's own
	// routing.
	sockoptKeys = map[string]*shape{
		"domainStrategy": nil, "tcpFastOpen": nil, "tcpKeepAliveInterval": nil,
		"tcpKeepAliveIdle": nil, "tcpCongestion": nil, "tcpUserTimeout": nil,
		"tcpMaxSeg": nil, "tcpWindowClamp": nil, "tcpMptcp": nil,
		"happyEyeballs": object(map[string]*shape{
			"prioritizeIPv6": nil, "tryDelayMs": nil, "interleave": nil, "maxConcurrentTry": nil,
		}),
		"TcpNoDelay": dropped, "mark": dropped,
	}
	muxKeys = map[string]*shape{"enabled": nil, "concurrency": nil, "xudpConcurrency": nil, "xudpProxyUDP443": nil}
)

// xhttpKeys returns what an xhttp stream may hold: its own fields, the
// extra object that carries the same fields, and, when download is set, a
// downloadSettings stream of its own, which may not hold another.
func xhttpKeys(download bool) map[string]*shape {
	keys := map[string]*shape{
		"host": nil, "path": nil, "mode": nil, "headers": freeObject,
		"xPaddingBytes": nil, "xPaddingObfsMode": nil, "xPaddingKey": nil,
		"xPaddingHeader": nil, "xPaddingPlacement": nil, "xPaddingMethod": nil,
		"uplinkHTTPMethod": nil, "sessionIDPlacement": nil, "sessionIDKey": nil,
		"sessionIDTable": nil, "sessionIDLength": nil, "seqPlacement": nil,
		"seqKey": nil, "uplinkDataPlacement": nil, "uplinkDataKey": nil,
		"uplinkChunkSize": nil, "noGRPCHeader": nil, "noSSEHeader": nil,
		"scMaxEachPostBytes": nil, "scMinPostsIntervalMs": nil,
		"scMaxBufferedPosts": nil, "scStreamUpServerSecs": nil, "xmux": freeObject,
	}
	extra := map[string]*shape{}
	for k, v := range keys {
		extra[k] = v
	}
	if download {
		downloadStream := object(map[string]*shape{
			"address": nil, "port": nil, "network": nil, "security": nil,
			"tlsSettings": object(tlsKeys), "realitySettings": object(realityKeys),
			"xhttpSettings": object(xhttpKeys(false)), "splithttpSettings": object(xhttpKeys(false)),
		})
		keys["downloadSettings"] = downloadStream
		extra["downloadSettings"] = downloadStream
	}
	keys["extra"] = object(extra)
	return keys
}

// streamKeys is what a door's streamSettings may hold. finalmask is taken
// out and checked on its own before these are (checkFinalMask).
var streamKeys = map[string]*shape{
	"network": nil, "security": nil,
	"tlsSettings": object(tlsKeys), "realitySettings": object(realityKeys),
	"tcpSettings": object(tcpKeys), "rawSettings": object(tcpKeys),
	"kcpSettings": object(kcpKeys), "wsSettings": object(wsKeys),
	"httpupgradeSettings": object(httpUpgradeKeys),
	"xhttpSettings":       object(xhttpKeys(true)), "splithttpSettings": object(xhttpKeys(true)),
	"grpcSettings": object(grpcKeys), "sockopt": object(sockoptKeys),
}

// settingsKeys is what each protocol's settings may hold: its servers, in
// the list form the core and the backend write.
var settingsKeys = map[string]map[string]*shape{
	"vless": {"vnext": objects(map[string]*shape{
		"address": nil, "port": nil,
		"users": objects(map[string]*shape{"id": nil, "encryption": nil, "flow": nil, "level": nil, "email": nil}),
	})},
	"vmess": {"vnext": objects(map[string]*shape{
		"address": nil, "port": nil,
		"users": objects(map[string]*shape{"id": nil, "security": nil, "experiments": nil, "alterId": nil, "level": nil, "email": nil}),
	})},
	"trojan": {"servers": objects(map[string]*shape{
		"address": nil, "port": nil, "password": nil, "flow": nil, "level": nil, "email": nil,
	})},
	"shadowsocks": {"servers": objects(map[string]*shape{
		"address": nil, "port": nil, "method": nil, "password": nil, "level": nil, "email": nil,
	})},
}

// splitterKeys is all a helper may hold: a freedom outbound that splits the
// TLS hello and does nothing else.
var splitterKeys = map[string]*shape{
	"tag": nil, "protocol": nil,
	"settings": object(map[string]*shape{
		"fragment": object(map[string]*shape{"packets": nil, "length": nil, "interval": nil, "maxSplit": nil}),
	}),
	"streamSettings": object(map[string]*shape{
		"network": nil,
		"sockopt": object(map[string]*shape{"TcpNoDelay": dropped, "mark": dropped}),
	}),
}

// hold checks v against s and returns it with the keys s drops left out.
func hold(path string, v any, s *shape) (any, error) {
	switch {
	case s == nil:
		if !plain(v) {
			return nil, fmt.Errorf("%s holds an object", path)
		}
		return v, nil
	case s.notTrue:
		if v == true {
			return nil, fmt.Errorf("%s may not be true", path)
		}
		return hold(path, v, nil)
	case s.free:
		m, ok := v.(map[string]any)
		if !ok {
			return nil, fmt.Errorf("%s is not an object", path)
		}
		for k, item := range m {
			if !plain(item) {
				return nil, fmt.Errorf("%s.%s holds an object", path, k)
			}
		}
		return m, nil
	case s.list:
		list, ok := v.([]any)
		if !ok {
			return nil, fmt.Errorf("%s is not a list", path)
		}
		for i, item := range list {
			held, err := holdObject(fmt.Sprintf("%s[%d]", path, i), item, s.keys)
			if err != nil {
				return nil, err
			}
			list[i] = held
		}
		return list, nil
	}
	return holdObject(path, v, s.keys)
}

func holdObject(path string, v any, keys map[string]*shape) (map[string]any, error) {
	m, ok := v.(map[string]any)
	if !ok {
		return nil, fmt.Errorf("%s is not an object", path)
	}
	for k, item := range m {
		s, known := keys[k]
		switch {
		case known && s != nil && s.dropped:
			delete(m, k)
		case known && s != nil && s.removed:
			return nil, fmt.Errorf("key %s.%s is refused by the pinned core", path, k)
		case known:
			held, err := hold(path+"."+k, item, s)
			if err != nil {
				return nil, err
			}
			m[k] = held
		case empty(item):
			delete(m, k)
		default:
			return nil, fmt.Errorf("key %s.%s is not allowed", path, k)
		}
	}
	return m, nil
}

// plain reports whether v holds no object.
func plain(v any) bool {
	switch x := v.(type) {
	case map[string]any:
		return false
	case []any:
		for _, item := range x {
			if !plain(item) {
				return false
			}
		}
	}
	return true
}

// empty reports whether the core reads v the same as no value at all.
func empty(v any) bool {
	switch x := v.(type) {
	case nil:
		return true
	case bool:
		return !x
	case string:
		return x == ""
	case json.Number:
		f, err := x.Float64()
		return err == nil && f == 0
	case map[string]any:
		return len(x) == 0
	case []any:
		return len(x) == 0
	}
	return false
}

// splitter is the fragment setting of a helper that splits the TLS hello.
type splitter map[string]any

// linkSplitTag is the tag of the splitter a link's fragment parameter
// brings: Android's freedom outbound for it is tagged "fragment"
// (TlsFragment.addSplitter). A backend helper under the same tag is the same
// splitter.
const linkSplitTag = "fragment"

// shareLinkSplit gives out, the outbound built from link l, the split of the
// group's splitter tagged linkSplitTag, or makes the link's split that
// splitter when no door before this one brought it. On Android every door
// with a split dials through that one splitter outbound, so the first door
// that brings it decides the numbers for all (TlsFragment.applyTo). Only a
// TLS door's split from the fragment parameter is shared. A link's own fm
// cuts the hello its own way, as it does on Android.
func shareLinkSplit(l *link.Link, out *xray.Outbound, splitters map[string]splitter) error {
	own := linkSplit(l, out.StreamSettings)
	if own == nil {
		return nil
	}
	shared, ok := splitters[linkSplitTag]
	if !ok {
		splitters[linkSplitTag] = own
		return nil
	}
	mask, err := encodeJSON(shared.mask())
	if err != nil {
		return err
	}
	out.StreamSettings.FinalMask = mask
	return nil
}

// linkSplit reads the split a link's fragment parameter put in stream: a
// finalmask of one TCP fragment mask on a TLS stream whose link has no fm
// parameter (link.fragmentMask). It returns nil for any other stream.
func linkSplit(l *link.Link, stream *xray.StreamSettings) splitter {
	if stream == nil || stream.Security != "tls" || len(stream.FinalMask) == 0 || l.Param("fm") != "" {
		return nil
	}
	var mask struct {
		TCP []struct {
			Type     string            `json:"type"`
			Settings map[string]string `json:"settings"`
		} `json:"tcp"`
	}
	if err := json.Unmarshal(stream.FinalMask, &mask); err != nil || len(mask.TCP) != 1 || mask.TCP[0].Type != "fragment" {
		return nil
	}
	settings := mask.TCP[0].Settings
	return splitter{"packets": settings["packets"], "length": settings["length"], "interval": settings["delay"]}
}

// mask is the finalmask that splits the hello the same way inside a door's
// own stream: freedom's interval is the mask's delay.
func (s splitter) mask() map[string]any {
	settings := map[string]any{}
	for from, to := range map[string]string{"packets": "packets", "length": "length", "interval": "delay", "maxSplit": "maxSplit"} {
		if v, ok := s[from]; ok && !empty(v) {
			settings[to] = v
		}
	}
	return map[string]any{"tcp": []any{map[string]any{"type": "fragment", "settings": settings}}}
}

// doorEntry is one door's entry of Request.DoorOutbounds that passed the
// app's checks.
type doorEntry struct {
	outbound map[string]any
	helpers  []map[string]any
}

// parseDoorEntry reads one entry, `{"outbound": {...}, "helper_outbounds":
// [...]}`, with the app's checks. It returns nil and no error for an entry
// that is empty.
func parseDoorEntry(text string) (*doorEntry, error) {
	if strings.TrimSpace(text) == "" {
		return nil, nil
	}
	root, err := decodeJSON([]byte(text))
	if err != nil {
		return nil, errors.New("it is not JSON")
	}
	m, ok := root.(map[string]any)
	if !ok {
		return nil, errors.New("it is not an object")
	}
	outbound, ok := m["outbound"].(map[string]any)
	if !ok {
		return nil, errors.New("it has no outbound object")
	}
	if !named(outbound) {
		return nil, errors.New("the outbound has no tag or protocol")
	}
	entry := &doorEntry{outbound: outbound}
	switch list := m["helper_outbounds"].(type) {
	case nil:
	case []any:
		tags := map[string]bool{}
		for _, item := range list {
			helper, ok := item.(map[string]any)
			if !ok || !named(helper) {
				return nil, errors.New("a helper has no tag or protocol")
			}
			tag := helper["tag"].(string)
			if reservedTag(tag) {
				return nil, errors.New("a helper takes one of the app's tags")
			}
			if tags[tag] {
				return nil, errors.New("two helpers share a tag")
			}
			tags[tag] = true
			entry.helpers = append(entry.helpers, helper)
		}
	default:
		return nil, errors.New("helper_outbounds is not a list")
	}
	return entry, nil
}

// named reports whether o has a tag and a protocol that are not blank.
func named(o map[string]any) bool {
	text := func(key string) bool {
		s, ok := o[key].(string)
		return ok && strings.TrimSpace(s) != ""
	}
	return text("tag") && text("protocol")
}

// doorOutbound turns one door's entry into the outbound the tunnel dials
// that door with, tagged tag, or returns nil when the entry is empty.
// splitters holds the splitters the doors before this one brought, by tag,
// and gets this door's under each tag no earlier door took. As on Android,
// where the doors share one splitter outbound per tag, a door may dial
// through a splitter an earlier door brought, and when an earlier door
// brought one under the same tag, that one's numbers apply. An error says
// why the entry cannot be used; the door is then dialled from its link.
func doorOutbound(ctx context.Context, text, tag string, splitters map[string]splitter, names *lookups) (*xray.Outbound, error) {
	entry, err := parseDoorEntry(text)
	if entry == nil || err != nil {
		return nil, err
	}
	out := entry.outbound
	protocol := out["protocol"].(string)
	if !doorProtocols[protocol] {
		return nil, fmt.Errorf("protocol %q is not one Fortiva serves", protocol)
	}

	own := map[string]splitter{}
	for _, helper := range entry.helpers {
		name := helper["tag"].(string)
		if helper["protocol"] != "freedom" {
			return nil, fmt.Errorf("helper %q is not a TLS hello splitter", name)
		}
		if _, err := holdObject("helper", helper, splitterKeys); err != nil {
			return nil, fmt.Errorf("helper %q is not a TLS hello splitter: %v", name, err)
		}
		settings, _ := helper["settings"].(map[string]any)
		fragment, ok := settings["fragment"].(map[string]any)
		if !ok {
			return nil, fmt.Errorf("helper %q is not a TLS hello splitter", name)
		}
		if stream, _ := helper["streamSettings"].(map[string]any); stream != nil {
			if network := stream["network"]; !empty(network) && network != "tcp" && network != "raw" {
				return nil, fmt.Errorf("helper %q is not a TLS hello splitter", name)
			}
		}
		own[name] = splitter(fragment)
	}

	// The stream's finalmask and the splitter it dials through are taken out
	// first: each is checked on its own, and the splitter becomes a mask.
	stream, _ := out["streamSettings"].(map[string]any)
	var finalMask, via any
	if stream != nil {
		finalMask, via = stream["finalmask"], nil
		delete(stream, "finalmask")
		if sockopt, ok := stream["sockopt"].(map[string]any); ok {
			via = sockopt["dialerProxy"]
			delete(sockopt, "dialerProxy")
		}
	}
	keys := map[string]*shape{
		"tag": nil, "protocol": nil,
		"settings":       object(settingsKeys[protocol]),
		"streamSettings": object(streamKeys),
		"mux":            object(muxKeys),
	}
	if _, err := holdObject("outbound", out, keys); err != nil {
		return nil, err
	}
	if !empty(finalMask) {
		if err := checkFinalMask(finalMask); err != nil {
			return nil, err
		}
		stream["finalmask"] = finalMask
	}
	if !empty(via) {
		name, ok := via.(string)
		if !ok {
			return nil, errors.New("its dialerProxy is not a tag")
		}
		split, ok := splitters[name]
		if !ok {
			split, ok = own[name]
		}
		if !ok {
			return nil, fmt.Errorf("it dials through %q, which no door brings", name)
		}
		if stream["finalmask"] != nil {
			return nil, errors.New("it has a finalmask and dials through a splitter")
		}
		stream["finalmask"] = split.mask()
	}
	if stream != nil {
		if sockopt, ok := stream["sockopt"].(map[string]any); ok && len(sockopt) == 0 {
			delete(stream, "sockopt")
		}
	}

	settings, _ := out["settings"].(map[string]any)
	name, err := pinServers(ctx, settings, names)
	if err != nil {
		return nil, err
	}
	if name != "" && stream != nil {
		keepName(stream, name)
	}

	for k, v := range own {
		if _, taken := splitters[k]; !taken {
			splitters[k] = v
		}
	}
	out["tag"] = tag
	raw, err := encodeJSON(out)
	if err != nil {
		return nil, err
	}
	return &xray.Outbound{Tag: tag, Protocol: protocol, Raw: raw}, nil
}

// DoorCheck is what a door check dials for a door with the backend's
// outbound (PingDoor).
type DoorCheck struct {
	// Config holds the outbound alone, tagged ProxyTag, as Ping holds a
	// link's.
	Config *xray.Config
	// Host and Port are the first server the outbound dials, by the address
	// its name was looked up to. The plain TCP connection beside a check
	// goes there. Port is 0 when the outbound names none.
	Host string
	Port int
}

// errNoEntry is PingDoor given an empty entry.
var errNoEntry = errors.New("the door has no backend outbound")

// PingDoor is Ping for a door with the backend's outbound: entry is the
// app's `{"outbound": {...}, "helper_outbounds": [...]}` for the door. The
// outbound is held to the lists the tunnel holds it to (doorOutbound) and
// put alone in the configuration, tagged ProxyTag and without mux, as
// Android's check runs it (DoorOutbounds.testConfig).
//
// split is the TLS hello split the app sends with every check,
// "tlshello,<lengths>,<gaps>", or "". An outbound that dials through a
// splitter tagged "fragment" and brings none under that tag gets that
// split, as on Android, where the app's splitter goes into every check's
// configuration under that tag. A helper of the door's own under the tag
// comes first. As in the tunnel, the split becomes a finalmask in the
// door's own stream.
//
// A server named by a host is looked up with resolve and dialled at its
// address. An error says why the outbound cannot be used; the check then
// dials the link, as the tunnel does.
func PingDoor(ctx context.Context, entry, split string, resolve Resolver) (*DoorCheck, error) {
	parsed, err := parseDoorEntry(entry)
	if err != nil {
		return nil, err
	}
	if parsed == nil {
		return nil, errNoEntry
	}
	splitters := map[string]splitter{}
	if s, ok := appSplitter(split); ok && !bringsTag(parsed.helpers, linkSplitTag) {
		splitters[linkSplitTag] = s
	}
	out, err := doorOutbound(ctx, entry, ProxyTag, splitters, &lookups{resolve: resolve})
	if err != nil {
		return nil, err
	}
	v, err := decodeJSON(out.Raw)
	if err != nil {
		return nil, err
	}
	m, ok := v.(map[string]any)
	if !ok {
		return nil, errors.New("a door outbound is not an object")
	}
	delete(m, "mux")
	if out.Raw, err = encodeJSON(m); err != nil {
		return nil, err
	}
	host, port := firstServer(m)
	return &DoorCheck{
		Config: &xray.Config{Log: &xray.Log{LogLevel: "none", Access: "none"}, Outbounds: []xray.Outbound{*out}},
		Host:   host,
		Port:   port,
	}, nil
}

// appSplitter is the splitter of split, the app's split in a link's
// fragment form, or false when split is not one (link.HelloSplit).
func appSplitter(split string) (splitter, bool) {
	lengths, gaps, ok := link.HelloSplit(split)
	if !ok {
		return nil, false
	}
	return splitter{"packets": "tlshello", "length": lengths, "interval": gaps}, true
}

// bringsTag reports whether one of helpers is tagged tag.
func bringsTag(helpers []map[string]any, tag string) bool {
	for _, helper := range helpers {
		if helper["tag"] == tag {
			return true
		}
	}
	return false
}

// firstServer is the address and port of the first server in an outbound's
// settings (vnext or servers), or "" and 0 when it names none.
func firstServer(out map[string]any) (string, int) {
	settings, _ := out["settings"].(map[string]any)
	servers, ok := settings["vnext"].([]any)
	if !ok {
		servers, _ = settings["servers"].([]any)
	}
	if len(servers) == 0 {
		return "", 0
	}
	server, _ := servers[0].(map[string]any)
	address, _ := server["address"].(string)
	var port int64
	switch p := server["port"].(type) {
	case json.Number:
		port, _ = p.Int64()
	case float64:
		port = int64(p)
	}
	if address == "" || port <= 0 || port > 65535 {
		return "", 0
	}
	return strings.Trim(address, "[]"), int(port)
}

// checkFinalMask allows what a link's fm parameter may hold: TCP fragment
// masks and nothing else. Other masks open raw sockets or send packets of
// their own.
func checkFinalMask(v any) error {
	raw, err := json.Marshal(v)
	if err != nil {
		return err
	}
	var mask struct {
		TCP []struct {
			Type     string `json:"type"`
			Settings struct {
				Packets  json.RawMessage `json:"packets"`
				Length   json.RawMessage `json:"length"`
				Delay    json.RawMessage `json:"delay"`
				Lengths  json.RawMessage `json:"lengths"`
				Delays   json.RawMessage `json:"delays"`
				MaxSplit json.RawMessage `json:"maxSplit"`
			} `json:"settings"`
		} `json:"tcp"`
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&mask); err != nil {
		return fmt.Errorf("finalmask: %v", err)
	}
	for i, m := range mask.TCP {
		if m.Type != "fragment" {
			return fmt.Errorf("finalmask: mask %d has type %q, only fragment is allowed", i, m.Type)
		}
	}
	return nil
}

// pinServers writes the looked-up address in place of every server's host
// name in settings, and returns the first server's name, or "" when it is
// named by an address.
func pinServers(ctx context.Context, settings map[string]any, names *lookups) (string, error) {
	servers, ok := settings["vnext"].([]any)
	if !ok {
		servers, ok = settings["servers"].([]any)
	}
	if !ok || len(servers) == 0 {
		return "", errors.New("it names no server")
	}
	first := ""
	for i, item := range servers {
		server, _ := item.(map[string]any)
		address, _ := server["address"].(string)
		if address == "" {
			return "", errors.New("it names no server")
		}
		if _, err := netip.ParseAddr(strings.Trim(address, "[]")); err == nil {
			continue
		}
		addr, err := names.addr(ctx, address)
		switch {
		case errors.Is(err, errNoAddresses):
			return "", &LookupError{"its server's name has no addresses"}
		case err != nil:
			return "", &LookupError{"its server's name does not resolve"}
		}
		server["address"] = addr.String()
		if i == 0 {
			first = address
		}
	}
	return first, nil
}

// LookupError is a backend outbound whose server's name did not resolve.
// The outbound itself passed the lists. A variant test's check reads it as a
// check that failed on the phone's network, not as a config it cannot use
// (PingConfig). The error never names the host.
type LookupError struct{ msg string }

func (e *LookupError) Error() string { return e.msg }

// keepName puts name, the host the outbound named its server by, where the
// core would otherwise have taken it from that server's address: the TLS or
// REALITY server name, or without either, the HTTP host of a ws,
// httpupgrade or xhttp stream. Only where the outbound names none.
func keepName(stream map[string]any, name string) {
	set := func(section, key string) {
		m, _ := stream[section].(map[string]any)
		if m == nil {
			m = map[string]any{}
			stream[section] = m
		}
		if empty(m[key]) {
			m[key] = name
		}
	}
	switch stream["security"] {
	case "tls":
		set("tlsSettings", "serverName")
		return
	case "reality":
		set("realitySettings", "serverName")
		return
	}
	section := ""
	switch stream["network"] {
	case "ws", "websocket":
		section = "wsSettings"
	case "httpupgrade":
		section = "httpupgradeSettings"
	case "xhttp", "splithttp":
		section = "xhttpSettings"
		if _, ok := stream["splithttpSettings"]; ok {
			section = "splithttpSettings"
		}
	default:
		return
	}
	if m, _ := stream[section].(map[string]any); m != nil {
		if headers, _ := m["headers"].(map[string]any); headers != nil {
			for k, v := range headers {
				if strings.EqualFold(k, "Host") && !empty(v) {
					return
				}
			}
		}
	}
	set(section, "host")
}

// decodeJSON reads JSON with its numbers kept as written.
func decodeJSON(raw []byte) (any, error) {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	var v any
	if err := dec.Decode(&v); err != nil {
		return nil, err
	}
	if dec.More() {
		return nil, errors.New("more than one value")
	}
	return v, nil
}

// encodeJSON writes v with its keys in order and no HTML escapes.
func encodeJSON(v any) (json.RawMessage, error) {
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimRight(b.Bytes(), "\n"), nil
}

// retag gives o another tag, inside its raw JSON too.
func retag(o *xray.Outbound, tag string) error {
	o.Tag = tag
	if o.Raw == nil {
		return nil
	}
	v, err := decodeJSON(o.Raw)
	if err != nil {
		return err
	}
	m, ok := v.(map[string]any)
	if !ok {
		return errors.New("a door outbound is not an object")
	}
	m["tag"] = tag
	o.Raw, err = encodeJSON(m)
	return err
}

// doorEntryAt is the entry of entries for the door at position i, or "".
func doorEntryAt(entries []string, i int) string {
	if i < len(entries) {
		return entries[i]
	}
	return ""
}
