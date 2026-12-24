package link

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/netip"
	"net/url"
	"reflect"
	"strings"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

const testID = "11111111-2222-3333-4444-555555555555"

func mustParse(t *testing.T, raw string) *Link {
	t.Helper()
	l, err := Parse(raw)
	if err != nil {
		t.Fatalf("%s: %v", raw, err)
	}
	return l
}

func mustOutbound(t *testing.T, raw string) *xray.Outbound {
	t.Helper()
	out, err := mustParse(t, raw).Outbound("proxy")
	if err != nil {
		t.Fatalf("%s: %v", raw, err)
	}
	return out
}

func vmessJSONLink(t *testing.T, fields map[string]any, enc *base64.Encoding) string {
	t.Helper()
	raw, err := json.Marshal(fields)
	if err != nil {
		t.Fatal(err)
	}
	return "vmess://" + enc.EncodeToString(raw)
}

func TestVLESS(t *testing.T) {
	out := mustOutbound(t, "vless://"+testID+"@[2001:db8::7]:443?type=tcp&security=reality&sni=www.example.com"+
		"&fp=chrome&pbk=cHVibGljLWtleQ&sid=ab12&spx=%2F&flow=xtls-rprx-vision#door%20one")
	want := xray.VLESSSettings{Vnext: []xray.VLESSServer{{
		Address: "2001:db8::7", Port: 443,
		Users: []xray.VLESSUser{{ID: testID, Encryption: "none", Flow: "xtls-rprx-vision"}},
	}}}
	if !reflect.DeepEqual(out.Settings, want) {
		t.Errorf("settings %+v", out.Settings)
	}
	s := out.StreamSettings
	if s.Network != "tcp" || s.TCPSettings.Header.Type != "none" || s.Security != "reality" {
		t.Errorf("stream %+v", s)
	}
	r := s.RealitySettings
	if r.ServerName != "www.example.com" || r.Fingerprint != "chrome" || r.PublicKey != "cHVibGljLWtleQ" || r.ShortID != "ab12" || r.SpiderX != "/" {
		t.Errorf("reality %+v", r)
	}
	if l := mustParse(t, "vless://"+testID+"@192.0.2.1:443?type=ws#door%20one"); l.Remarks != "door one" {
		t.Errorf("remarks %q", l.Remarks)
	}
}

func TestVMessJSONForm(t *testing.T) {
	fields := map[string]any{
		"v": "2", "ps": "made-up", "add": "192.0.2.20", "port": "443", "id": testID, "aid": "0",
		"scy": "aes-128-gcm", "net": "ws", "type": "none", "host": "cdn.example.net", "path": "/vm",
		"tls": "tls", "sni": "", "alpn": "h2,http/1.1", "fp": "chrome",
	}
	for name, enc := range map[string]*base64.Encoding{
		"standard": base64.StdEncoding, "url-safe unpadded": base64.RawURLEncoding,
	} {
		t.Run(name, func(t *testing.T) {
			out := mustOutbound(t, vmessJSONLink(t, fields, enc))
			want := xray.VMessSettings{Vnext: []xray.VMessServer{{
				Address: "192.0.2.20", Port: 443,
				Users: []xray.VMessUser{{ID: testID, Security: "aes-128-gcm"}},
			}}}
			if out.Protocol != "vmess" || !reflect.DeepEqual(out.Settings, want) {
				t.Errorf("%s %+v", out.Protocol, out.Settings)
			}
			s := out.StreamSettings
			if s.Network != "ws" || s.WSSettings.Path != "/vm" || s.WSSettings.Headers["Host"] != "cdn.example.net" {
				t.Errorf("ws %+v", s.WSSettings)
			}
			// No sni: the ws Host names the server; h2 is dropped on ws.
			if tls := s.TLSSettings; tls.ServerName != "cdn.example.net" || !reflect.DeepEqual(tls.ALPN, []string{"http/1.1"}) {
				t.Errorf("tls %+v", tls)
			}
		})
	}

	// A number for the port, no cipher, and grpc: path is the service name.
	// v2rayN's description gives grpc no mode and no authority, so type and
	// host are not read for it, and with no sni an address gives no name.
	out := mustOutbound(t, vmessJSONLink(t, map[string]any{
		"add": "192.0.2.21", "port": 2053, "id": testID, "net": "grpc", "type": "multi",
		"host": "g.example.net", "path": "svc", "tls": "tls",
	}, base64.StdEncoding))
	if u := out.Settings.(xray.VMessSettings).Vnext[0]; u.Port != 2053 || u.Users[0].Security != "auto" {
		t.Errorf("server %+v", u)
	}
	g := out.StreamSettings.GRPCSettings
	if g.ServiceName != "svc" || g.Authority != "" || g.MultiMode {
		t.Errorf("grpc %+v, want the service name alone", g)
	}
	if sn := out.StreamSettings.TLSSettings.ServerName; sn != "" {
		t.Errorf("server name %q, want none", sn)
	}

	// tcp with the http header: host is a list, path is one path.
	out = mustOutbound(t, vmessJSONLink(t, map[string]any{
		"add": "192.0.2.21", "port": "80", "id": testID, "net": "tcp", "type": "http",
		"host": "a.example.net,b.example.net", "path": "/a,/b",
	}, base64.StdEncoding))
	req := out.StreamSettings.TCPSettings.Header.Request
	if out.StreamSettings.TCPSettings.Header.Type != "http" || !reflect.DeepEqual(req.Path, []string{"/a,/b"}) ||
		!reflect.DeepEqual(req.Headers["Host"], []string{"a.example.net", "b.example.net"}) {
		t.Errorf("tcp header %+v", out.StreamSettings.TCPSettings.Header)
	}
}

func TestVMessJSONWithoutID(t *testing.T) {
	vmess := vmessJSONLink(t, map[string]any{"add": "192.0.2.20", "port": "443", "net": "tcp"}, base64.StdEncoding)
	if _, err := Parse(vmess); !errors.Is(err, ErrInvalid) {
		t.Errorf("a vmess JSON link without an id: %v", err)
	}
}

func TestVMessURIForm(t *testing.T) {
	out := mustOutbound(t, "vmess://"+testID+"@192.0.2.22:443?type=grpc&security=tls&sni=g.example.net&serviceName=svc&mode=gun#uri")
	want := xray.VMessSettings{Vnext: []xray.VMessServer{{
		Address: "192.0.2.22", Port: 443,
		Users: []xray.VMessUser{{ID: testID, Security: "auto"}},
	}}}
	if !reflect.DeepEqual(out.Settings, want) {
		t.Errorf("settings %+v", out.Settings)
	}
	if g := out.StreamSettings.GRPCSettings; g.ServiceName != "svc" || g.MultiMode {
		t.Errorf("grpc %+v", g)
	}
	if l := mustParse(t, "vmess://"+testID+"@192.0.2.22:443?type=tcp&encryption=chacha20-poly1305"); l.Encryption != "chacha20-poly1305" {
		t.Errorf("cipher %q", l.Encryption)
	}
}

func TestTrojan(t *testing.T) {
	// No query: tcp and TLS. A ':' in the password is kept.
	out := mustOutbound(t, "trojan://pass:word@tr.example.net:443#t")
	want := xray.TrojanSettings{Servers: []xray.TrojanServer{{Address: "tr.example.net", Port: 443, Password: "pass:word"}}}
	if out.Protocol != "trojan" || !reflect.DeepEqual(out.Settings, want) {
		t.Errorf("%s %+v", out.Protocol, out.Settings)
	}
	s := out.StreamSettings
	if s.Network != "tcp" || s.Security != "tls" || s.TLSSettings.ServerName != "tr.example.net" {
		t.Errorf("stream %+v %+v", s, s.TLSSettings)
	}
	// An address is no server name.
	if sn := mustOutbound(t, "trojan://p@192.0.2.30:443").StreamSettings.TLSSettings.ServerName; sn != "" {
		t.Errorf("server name %q for an address", sn)
	}
	if s := mustOutbound(t, "trojan://p@192.0.2.31:8080?type=tcp&security=none").StreamSettings; s.Security != "" || s.TLSSettings != nil {
		t.Errorf("security=none: %+v", s)
	}
	if s := mustOutbound(t, "trojan://p@192.0.2.31:443?type=ws&host=cdn.example.net&path=%2Ftr").StreamSettings; s.Security != "tls" ||
		s.WSSettings.Path != "/tr" || s.TLSSettings.ServerName != "cdn.example.net" {
		t.Errorf("ws: %+v %+v", s.WSSettings, s.TLSSettings)
	}
	out, err := mustParse(t, "trojan://p@tr.example.net:443").OutboundAt("proxy", netip.MustParseAddr("192.0.2.30"))
	if err != nil {
		t.Fatal(err)
	}
	if got := out.Settings.(xray.TrojanSettings).Servers[0].Address; got != "192.0.2.30" {
		t.Errorf("dials %s, want the looked-up address", got)
	}
	if got := out.StreamSettings.TLSSettings.ServerName; got != "tr.example.net" {
		t.Errorf("server name %q, want the name", got)
	}
}

// A trojan link's security is read in any case and without white space
// around it, as Android's Xray reads "TLS" and as the app and the backend
// check a shared link before they list it. Read as written, these links
// were dialled without TLS on Windows, macOS and iOS.
func TestTrojanSecurityInAnyCase(t *testing.T) {
	for query, want := range map[string]string{
		"security=TLS":                        "tls",
		"security=Tls&type=ws&path=%2Ftr":     "tls",
		"security=%20tls":                     "tls",
		"security=+TLS+":                      "tls",
		"security=%1Ctls%09":                  "tls",
		"security=%EF%BB%BFtls":               "tls",
		"security=REALITY&pbk=cHVibGljLWtleQ": "reality",
		// Blank is as if the link named none: TLS.
		"security=%20":  "tls",
		"security=NONE": "",
		"security=none": "",
	} {
		raw := "trojan://made-up-password@192.0.2.31:443?" + query
		if got := mustParse(t, raw).Security(); got != want {
			t.Errorf("%s: security %q, want %q", query, got, want)
		}
		s := mustOutbound(t, raw).StreamSettings
		if s.Security != want {
			t.Errorf("%s: stream security %q, want %q", query, s.Security, want)
		}
		if (s.TLSSettings != nil) != (want == "tls") || (s.RealitySettings != nil) != (want == "reality") {
			t.Errorf("%s: tls %+v reality %+v", query, s.TLSSettings, s.RealitySettings)
		}
	}
	// A vless link's security is read as written, as Android reads it.
	if got := mustParse(t, "vless://"+testID+"@192.0.2.1:443?security=TLS").Security(); got != "" {
		t.Errorf("vless security=TLS: %q, want none", got)
	}
}

func TestShadowsocks(t *testing.T) {
	b64 := base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass-1"))
	cases := []struct {
		link             string
		address          string
		port             int
		method, password string
	}{
		{"ss://" + b64 + "@192.0.2.40:8388#s", "192.0.2.40", 8388, "aes-256-gcm", "pass-1"},
		{"ss://chacha20-ietf-poly1305:pass-2@ss.example.net:8388#s", "ss.example.net", 8388, "chacha20-ietf-poly1305", "pass-2"},
		{"ss://" + base64.StdEncoding.EncodeToString([]byte("aes-256-gcm:pa@ss-3@192.0.2.43:8388")) + "#legacy", "192.0.2.43", 8388, "aes-256-gcm", "pa@ss-3"},
		{"ss://" + base64.StdEncoding.EncodeToString([]byte("aes-128-gcm:pass-4@[2001:db8::43]:8388")), "2001:db8::43", 8388, "aes-128-gcm", "pass-4"},
	}
	for _, c := range cases {
		out := mustOutbound(t, c.link)
		want := xray.ShadowsocksSettings{Servers: []xray.ShadowsocksServer{{
			Address: c.address, Port: c.port, Method: c.method, Password: c.password,
		}}}
		if out.Protocol != "shadowsocks" || !reflect.DeepEqual(out.Settings, want) {
			t.Errorf("%s: %s %+v", c.link, out.Protocol, out.Settings)
		}
		if s := out.StreamSettings; s.Network != "tcp" || s.TCPSettings.Header.Type != "none" || s.Security != "" {
			t.Errorf("%s: stream %+v", c.link, s)
		}
	}

	// simple-obfs in http mode is the tcp http header: obfs-host is the
	// Host, obfs-uri the path. simple-obfs has no option named path, so one
	// is not read.
	for opts, path := range map[string]string{
		"%3Bobfs-uri%3D%2Furi":                   "/uri",
		"%3Bpath%3D%2Falias%3Bobfs-uri%3D%2Furi": "/uri",
		"%3Bpath%3D%2Falias":                     "/",
		"":                                       "/",
	} {
		for _, name := range []string{"obfs-local", "simple-obfs"} {
			out := mustOutbound(t, "ss://"+b64+"@192.0.2.45:8388/?plugin="+name+"%3Bobfs%3Dhttp%3Bobfs-host%3Dobfs.example.net"+opts+"#o")
			s := out.StreamSettings
			h := s.TCPSettings.Header
			if s.Network != "tcp" || h.Type != "http" || !reflect.DeepEqual(h.Request.Path, []string{path}) ||
				!reflect.DeepEqual(h.Request.Headers["Host"], []string{"obfs.example.net"}) {
				t.Errorf("%s %s: obfs header %+v, want path %s", name, opts, h, path)
			}
		}
	}

	// The vless fields in the query.
	out := mustOutbound(t, "ss://"+b64+"@192.0.2.46:443?type=ws&security=tls&sni=cdn.example.net&path=%2Fss#w")
	if s := out.StreamSettings; s.Network != "ws" || s.Security != "tls" || s.TLSSettings.ServerName != "cdn.example.net" {
		t.Errorf("ss over ws and tls: %+v", s)
	}
}

func TestTransports(t *testing.T) {
	base := "vless://" + testID + "@192.0.2.1:443?"
	cases := []struct {
		query   string
		network string
	}{
		{"type=tcp", "tcp"},
		{"type=", "tcp"},
		{"type=raw", "tcp"},
		{"type=kcp", "kcp"},
		{"type=kcp&headerType=none&seed=", "kcp"},
		{"type=ws", "ws"},
		{"type=websocket", "ws"},
		{"type=httpupgrade", "httpupgrade"},
		{"type=xhttp&mode=packet-up", "xhttp"},
		{"type=splithttp", "xhttp"},
		{"type=grpc", "grpc"},
	}
	for _, c := range cases {
		s := mustOutbound(t, base+c.query).StreamSettings
		if s.Network != c.network {
			t.Errorf("%s: network %q, want %q", c.query, s.Network, c.network)
		}
	}
	s := mustOutbound(t, base+"type=ws").StreamSettings
	if s.WSSettings.Path != "/" {
		t.Errorf("ws path %q, want /", s.WSSettings.Path)
	}
	s = mustOutbound(t, base+"type=grpc&serviceName=svc&mode=multi").StreamSettings
	if g := s.GRPCSettings; g.ServiceName != "svc" || !g.MultiMode {
		t.Errorf("grpc %+v", g)
	}
	// No keepalive: the core sends no pings unless a timeout is set.
	if text, _ := json.Marshal(s.GRPCSettings); strings.Contains(string(text), "timeout") {
		t.Errorf("grpc settings %s set a keepalive", text)
	}
	s = mustOutbound(t, base+"type=xhttp&path=%2Fx&host=cdn.example.net&mode=auto&extra=%7B%22xPaddingBytes%22%3A%22100-1000%22%7D").StreamSettings
	if x := s.XHTTPSettings; x.Path != "/x" || x.Host != "cdn.example.net" || x.Mode != "auto" || string(x.Extra) != `{"xPaddingBytes":"100-1000"}` {
		t.Errorf("xhttp %+v", x)
	}
}

// TestRepeatedField checks that a field named twice keeps its first value,
// as url.Values.Get reads it, an empty one included.
func TestRepeatedField(t *testing.T) {
	q, err := readQuery("sni=first.example.net&sni=second.example.net&fp=&fp=chrome&type=ws&amp;type=grpc")
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]string{"sni": "first.example.net", "fp": "", "type": "ws"}
	if !reflect.DeepEqual(q, want) {
		t.Errorf("fields %v, want %v", q, want)
	}
	s := mustOutbound(t, "vless://"+testID+"@192.0.2.1:443?type=ws&type=grpc&security=tls&sni=first.example.net&sni=second.example.net").StreamSettings
	if s.Network != "ws" || s.TLSSettings.ServerName != "first.example.net" {
		t.Errorf("network %q, server name %q, want the first of each", s.Network, s.TLSSettings.ServerName)
	}
}

// TestNoFieldsTakesTheDefaults checks that a vless or vmess URI link with
// no query is read with the share-link format's defaults: tcp, no security,
// and the protocol's default encryption.
func TestNoFieldsTakesTheDefaults(t *testing.T) {
	for raw, cipher := range map[string]string{
		"vless://" + testID + "@192.0.2.1:443":       "none",
		"vless://" + testID + "@192.0.2.1:443?#door": "none",
		"vmess://" + testID + "@192.0.2.1:443":       "auto",
		"vmess://" + testID + "@192.0.2.1:443?#door": "auto",
	} {
		l := mustParse(t, raw)
		if l.Encryption != cipher || l.Flow != "" || l.Security() != "" || l.Network() != "tcp" {
			t.Errorf("%s: encryption %q, security %q, network %q", raw, l.Encryption, l.Security(), l.Network())
		}
		s := mustOutbound(t, raw).StreamSettings
		if s.Network != "tcp" || s.TCPSettings.Header.Type != "none" || s.Security != "" {
			t.Errorf("%s: stream %+v", raw, s)
		}
	}
}

func TestServerName(t *testing.T) {
	cases := []struct {
		link, want string
	}{
		{"vless://" + testID + "@door.example.net:443?type=ws&security=tls&sni=front.example.org&host=cdn.example.net", "front.example.org"},
		{"vless://" + testID + "@door.example.net:443?type=ws&security=tls&host=cdn.example.net", "cdn.example.net"},
		{"vless://" + testID + "@door.example.net:443?type=ws&security=tls", "door.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=ws&security=tls&host=cdn.example.net", "cdn.example.net"},
		{"vless://" + testID + "@door.example.net:443?type=ws&security=tls&host=198.51.100.1", "door.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=ws&security=tls&host=198.51.100.1", ""},
		// Only a ws, httpupgrade or xhttp request's Host names the server:
		// grpc's authority, the Host of tcp's http header and a tcp host
		// field do not.
		{"vless://" + testID + "@192.0.2.1:443?type=grpc&security=tls&authority=g.example.net", ""},
		{"vless://" + testID + "@door.example.net:443?type=grpc&security=tls&authority=g.example.net", "door.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls&headerType=http&host=a.example.net,b.example.net", ""},
		{"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls&host=a.example.net", ""},
		{"trojan://made-up-password@192.0.2.1:443?host=a.example.net", ""},
		{"vless://" + testID + "@192.0.2.1:443?type=websocket&security=tls&host=cdn.example.net", "cdn.example.net"},
		{"vless://" + testID + "@door.example.net:443?type=tcp&security=tls&host=198.51.100.1", "door.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls", ""},
		{"vless://" + testID + "@192.0.2.1:443?type=httpupgrade&security=tls&host=cdn.example.net", "cdn.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=xhttp&security=tls&host=cdn.example.net", "cdn.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=grpc&security=tls&host=cdn.example.net", ""},
		// mKCP has no request host, so a host field gives no name.
		{"vless://" + testID + "@door.example.net:443?type=kcp&security=tls&host=cdn.example.net", "door.example.net"},
		{"vless://" + testID + "@192.0.2.1:443?type=kcp&security=tls&host=cdn.example.net", ""},
		{"vless://" + testID + "@192.0.2.1:443?type=tcp&security=reality&pbk=cHVibGljLWtleQ&host=a.example.net", ""},
		{"vless://" + testID + "@192.0.2.1:443?type=tcp&security=reality&pbk=cHVibGljLWtleQ&sni=www.example.com", "www.example.com"},
	}
	for _, c := range cases {
		s := mustOutbound(t, c.link).StreamSettings
		got := ""
		if s.TLSSettings != nil {
			got = s.TLSSettings.ServerName
		} else {
			got = s.RealitySettings.ServerName
		}
		if got != c.want {
			t.Errorf("%s: server name %q, want %q", c.link, got, c.want)
		}
	}
}

func TestOutboundAtKeepsTheName(t *testing.T) {
	l := mustParse(t, "vless://"+testID+"@door.example.net:80?type=ws&security=none&path=%2Fws")
	out, err := l.OutboundAt("proxy@1", netip.MustParseAddr("192.0.2.30"))
	if err != nil {
		t.Fatal(err)
	}
	if got := out.Settings.(xray.VLESSSettings).Vnext[0].Address; got != "192.0.2.30" {
		t.Errorf("dials %s, want the looked-up address", got)
	}
	// A plain ws door sends its name as the Host, not the address.
	if got := out.StreamSettings.WSSettings.Headers["Host"]; got != "door.example.net" {
		t.Errorf("Host %q", got)
	}
	l = mustParse(t, "vless://"+testID+"@door.example.net:443?type=tcp&security=tls")
	out, err = l.OutboundAt("proxy", netip.MustParseAddr("2001:db8::8"))
	if err != nil {
		t.Fatal(err)
	}
	if got := out.Settings.(xray.VLESSSettings).Vnext[0].Address; got != "2001:db8::8" {
		t.Errorf("dials %s", got)
	}
	if got := out.StreamSettings.TLSSettings.ServerName; got != "door.example.net" {
		t.Errorf("server name %q, want the door's name", got)
	}
}

func TestSplit(t *testing.T) {
	base := "vless://" + testID + "@192.0.2.1:443?type=ws&security=tls&sni=cdn.example.net&fragment="
	if fm := mustOutbound(t, base+"tlshello,10-20,1-2").StreamSettings.FinalMask; string(fm) !=
		`{"tcp":[{"settings":{"delay":"1-2","length":"10-20","packets":"tlshello"},"type":"fragment"}]}` {
		t.Errorf("split %s", fm)
	}
	if fm := mustOutbound(t, base+"%20tlshello%20,%20100-200%20,%205%20").StreamSettings.FinalMask; fm == nil {
		t.Error("spaces around the parts must not stop the split")
	}
	// A length with an end at 0 makes the core refuse the whole config, so
	// the hello is sent whole instead. A gap of 0 is fine.
	for _, value := range []string{"tlshello,0-20,1-2", "tlshello,20-0,1-2", "tlshello,0,1", "tlshello,0000,1", "off", "tlshello,10-20"} {
		if fm := mustOutbound(t, base+value).StreamSettings.FinalMask; fm != nil {
			t.Errorf("%s: split %s, want none", value, fm)
		}
	}
	if fm := mustOutbound(t, base+"tlshello,10-20,0").StreamSettings.FinalMask; fm == nil {
		t.Error("a gap of 0 must still split")
	}
	reality := "vless://" + testID + "@192.0.2.1:443?type=tcp&security=reality&pbk=cHVibGljLWtleQ&fragment=tlshello,10-20,1-2"
	if fm := mustOutbound(t, reality).StreamSettings.FinalMask; fm != nil {
		t.Errorf("a REALITY door is never split: %s", fm)
	}
}

// TestKCP checks a kcp door's settings: no kcpSettings, so the core's
// defaults apply, and the old header and seed as mkcp-legacy UDP masks, the
// seal first.
func TestKCP(t *testing.T) {
	base := "vless://" + testID + "@192.0.2.1:4000?type=kcp&"
	cases := []struct {
		query string
		mask  string
	}{
		{"", `{"udp":[{"type":"mkcp-legacy"}]}`},
		{"headerType=none&seed=", `{"udp":[{"type":"mkcp-legacy"}]}`},
		{"seed=s33d", `{"udp":[{"settings":{"value":"s33d"},"type":"mkcp-legacy"}]}`},
		{"headerType=wechat-video&seed=s33d",
			`{"udp":[{"settings":{"value":"s33d"},"type":"mkcp-legacy"},{"settings":{"header":"wechat"},"type":"mkcp-legacy"}]}`},
		{"headerType=%20SRTP%20",
			`{"udp":[{"type":"mkcp-legacy"},{"settings":{"header":"srtp"},"type":"mkcp-legacy"}]}`},
		// A dns header asks for the link's host.
		{"headerType=dns&host=k.example.net",
			`{"udp":[{"type":"mkcp-legacy"},{"settings":{"header":"dns","value":"k.example.net"},"type":"mkcp-legacy"}]}`},
	}
	for _, c := range cases {
		s := mustOutbound(t, base+c.query).StreamSettings
		if got := string(s.FinalMask); got != c.mask {
			t.Errorf("%s: finalmask %s, want %s", c.query, got, c.mask)
		}
		if text, _ := json.Marshal(s); strings.Contains(string(text), "kcpSettings") {
			t.Errorf("%s: stream %s sets kcpSettings", c.query, text)
		}
	}

	// The vmess JSON form carries the header in type and the seed in path.
	vmess := vmessJSONLink(t, map[string]any{
		"v": "2", "add": "192.0.2.21", "port": "4000", "id": testID,
		"net": "kcp", "type": "wechat-video", "path": "kcp-seed",
	}, base64.StdEncoding)
	if got, want := string(mustOutbound(t, vmess).StreamSettings.FinalMask),
		`{"udp":[{"settings":{"value":"kcp-seed"},"type":"mkcp-legacy"},{"settings":{"header":"wechat"},"type":"mkcp-legacy"}]}`; got != want {
		t.Errorf("vmess kcp: finalmask %s, want %s", got, want)
	}

	// Over TLS, a kcp door is never split, and a link's own fm is added
	// after the kcp masks, which stay the innermost.
	tls := base + "security=tls&sni=k.example.net&seed=s33d&"
	if got, want := string(mustOutbound(t, tls+"fragment=tlshello,10-20,1-2").StreamSettings.FinalMask),
		`{"udp":[{"settings":{"value":"s33d"},"type":"mkcp-legacy"}]}`; got != want {
		t.Errorf("kcp with a split: finalmask %s, want %s", got, want)
	}
	fm := `{"tcp":[{"type":"fragment","settings":{"packets":"tlshello","length":"10-20","delay":"1-2"}}]}`
	var got, want map[string]any
	if err := json.Unmarshal(mustOutbound(t, tls+"fm="+url.QueryEscape(fm)).StreamSettings.FinalMask, &got); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(`{"udp":[{"type":"mkcp-legacy","settings":{"value":"s33d"}}],`+fm[1:]), &want); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("kcp with fm: finalmask %v, want %v", got, want)
	}
}

// TestAllowInsecure checks that allowInsecure=1 is not passed on: the core
// refuses a config with it, so the door is dialled with its certificate
// checked, as on Android.
func TestAllowInsecure(t *testing.T) {
	for _, raw := range []string{
		"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls&sni=door.example.net&allowInsecure=1",
		"trojan://secret@192.0.2.1:443?sni=door.example.net&allowInsecure=1",
	} {
		out := mustOutbound(t, raw)
		stream, err := json.Marshal(out.StreamSettings)
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(string(stream), "allowInsecure") {
			t.Errorf("%s: writes allowInsecure: %s", raw, stream)
		}
		if tls := out.StreamSettings.TLSSettings; tls == nil || tls.ServerName != "door.example.net" {
			t.Errorf("%s: tls %+v", raw, tls)
		}
	}
}

func TestRefused(t *testing.T) {
	for _, raw := range []string{
		"",
		"not a link",
		"tuic://" + testID + ":pw@192.0.2.64:443",
		"vless://@192.0.2.1:443?type=tcp",                                       // no id
		"vless://" + testID + "@192.0.2.1:0?type=tcp",                           // port 0
		"vless://" + testID + "@192.0.2.1?type=tcp",                             // no port
		"vless://" + testID + "@192.0.2.1:65536?type=tcp",                       // port out of range
		"vless://" + testID + "@192.0.2.1:443?type=ws&path=%2Fa+b&spx=%zz",      // a bad escape in the query
		"vless://" + testID + "@192.0.2.1:443?type=h2&security=tls",             // removed from the core
		"vless://" + testID + "@192.0.2.1:443?type=quic",                        // removed from the core
		"vless://" + testID + "@192.0.2.1:443?type=carrier-pigeon",              // unknown
		"vless://" + testID + "@192.0.2.1:443?type=kcp&headerType=wechat-voice", // no such mKCP header
		"vless://" + testID + "@192.0.2.1:443?type=tcp&security=reality",        // no public key
		"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls&fm=preset",
		"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls&fm=" + url.QueryEscape(`{"tcp":[{"type":"fragment","settings":{}}]} x`), // text after the JSON
		"vmess://abc",
		"vless://" + testID + "@192.0.2.1:443?type=http&security=tls", // removed from the core
		"vless://" + testID + "@192.0.2.1:443?type=h3&security=tls",   // removed from the core
		"trojan://@192.0.2.1:443",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("rc4-md5:pass")) + "@192.0.2.40:8388", // a cipher the core lacks
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm")) + "@192.0.2.40:8388",  // no password
		"ss://" + base64.StdEncoding.EncodeToString([]byte("aes-256-gcm:pass")),                     // legacy without a server
		// A plugin the core cannot run, and simple-obfs in a form it cannot send.
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass")) + "@192.0.2.40:8388/?plugin=v2ray-plugin%3Bmode%3Dwebsocket",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass")) + "@192.0.2.40:8388/?plugin=obfs-local%3Bobfs%3Dtls%3Bobfs-host%3Dexample.com",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass")) + "@192.0.2.40:8388/?plugin=obfs-local",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass")) + "@192.0.2.40:8388/?type=ws&plugin=obfs-local%3Bobfs%3Dhttp",
	} {
		l, err := Parse(raw)
		if err == nil {
			_, err = l.Outbound("proxy")
		}
		if !errors.Is(err, ErrInvalid) {
			t.Errorf("%q: got %v, want ErrInvalid", raw, err)
		}
	}
}

// TestErrorsHoldNoCredential checks that a refused link's error quotes
// neither the link nor its id or password. url.Parse's own errors quote the
// whole URL.
func TestErrorsHoldNoCredential(t *testing.T) {
	const secret = "made-up-secret-7f3a"
	for _, raw := range []string{
		"vless://" + secret + "@192.0.2.1:44x3?type=tcp",
		"vless://" + secret + "@192.0.2.1:443%zz?type=tcp",
		"vless://" + secret + "%zz@192.0.2.1:443?type=tcp",
		"vless://" + secret + "@192.0.2.1:443?type=tcp#%zz",
		"vless://" + secret + "@[2001:db8::1:443?type=tcp",
		"vless://" + secret + "@192.0.2.1:443?type=tcp&sid=" + secret + "%zz",
		"vless://" + secret + "@192.0.2.1:443?type=" + secret,
		"ss://aes-256-gcm:" + secret + "@192.0.2.40:8388/?plugin=v2ray-plugin%3Bpath%3D" + secret,
		"trojan://" + secret + "@192.0.2.1:99999",
		"trojan://" + secret + "@bad%20host:443",
		"ss://aes-256-gcm:" + secret + "%zz@192.0.2.40:8388",
		"ss://rc4-md5:" + secret + "@192.0.2.40:8388",
		"ss://aes-256-gcm:" + secret + "@192.0.2.40",
		"vmess://" + base64.StdEncoding.EncodeToString([]byte(`{"add":"192.0.2.1","port":"x","id":"`+secret+`"}`)),
		"vmess://" + base64.StdEncoding.EncodeToString([]byte(`{"id":"`+secret+`",`)),
		secret + "://x",
	} {
		l, err := Parse(raw)
		if err == nil {
			_, err = l.Outbound("proxy")
		}
		if err == nil {
			t.Errorf("%s: read, want refused", raw)
			continue
		}
		if msg := err.Error(); strings.Contains(msg, secret) || strings.Contains(msg, "192.0.2") {
			t.Errorf("the error quotes the link: %s", msg)
		}
	}
}

func TestSecurityAndNetwork(t *testing.T) {
	for raw, want := range map[string][2]string{
		"vless://" + testID + "@192.0.2.1:443?type=tcp&security=reality&pbk=cHVibGljLWtleQ": {"reality", "tcp"},
		"vless://" + testID + "@192.0.2.1:443?type=websocket&security=tls":                  {"tls", "ws"},
		"vless://" + testID + "@192.0.2.1:443?security=none":                                {"", "tcp"},
		"trojan://made-up-password@192.0.2.31:443?type=grpc&serviceName=s":                  {"tls", "grpc"},
	} {
		l, err := Parse(raw)
		if err != nil {
			t.Fatal(err)
		}
		if got := [2]string{l.Security(), l.Network()}; got != want {
			t.Errorf("%s: got %v, want %v", raw, got, want)
		}
	}
}

// The app's split, which it sends with every door check, is read as a
// link's fragment parameter is.
func TestHelloSplit(t *testing.T) {
	for value, want := range map[string][2]string{
		"tlshello,10-20,1-2":     {"10-20", "1-2"},
		" tlshello , 200 , 10 ":  {"200", "10"},
		"tlshello,100-200,10-20": {"100-200", "10-20"},
	} {
		lengths, gaps, ok := HelloSplit(value)
		if !ok || lengths != want[0] || gaps != want[1] {
			t.Errorf("%q: %q %q %v, want %q", value, lengths, gaps, ok, want)
		}
	}
	for _, value := range []string{"", "off", "tlshello,0-20,1-2", "tlshello,20-0,1-2", "tlshello,0000,1", "1-3,10-20,1-2", "tlshello,10-20", "tlshello,a,1"} {
		if lengths, gaps, ok := HelloSplit(value); ok {
			t.Errorf("%q read as %q %q", value, lengths, gaps)
		}
	}
}
