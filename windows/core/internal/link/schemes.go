package link

import (
	"bytes"
	"cmp"
	"encoding/json"
	"net/url"
	"strings"
	"unicode"
)

// fromURI reads the URI form that vless and vmess links share in the
// share-link proposal (XTLS/Xray-core discussion 716):
//
//	scheme://uuid@remote-host:remote-port?fields#descriptive-text
//
// The proposal warns that not every link has a "?", and gives every field a
// default, so a link without fields is read with the defaults: tcp, no
// security, and noCipher as the encryption ("none" for vless, "auto" for
// vmess). An encryption field that is there but empty gets the default too.
// flow is a vless field; a vmess user has none.
func fromURI(protocol, raw, noCipher string) (*Link, error) {
	u, err := readURL(raw)
	if err != nil {
		return nil, err
	}
	l := &Link{
		Protocol:   protocol,
		Remarks:    u.remarks,
		Address:    u.address,
		Port:       u.port,
		ID:         userText(u.user),
		Encryption: cmp.Or(u.query["encryption"], noCipher),
		security:   u.query["security"],
		params:     u.query,
	}
	if l.ID == "" {
		return nil, invalid("no user id")
	}
	if protocol == VLESS {
		l.Flow = u.query["flow"]
	}
	return l, nil
}

// readVMess tells the two vmess forms apart. v2rayN's is base64 of a JSON
// object, which may be followed by #name. The URI form holds "@" and ":",
// which base64 has not, so text that does not decode is read as the URI.
func readVMess(raw, afterScheme string) (*Link, error) {
	encoded, _, _ := strings.Cut(afterScheme, "#")
	if text, ok := decodeBase64(encoded); ok {
		return fromVMessJSON(text)
	}
	return fromURI(VMess, raw, "auto")
}

// vmessShare is v2rayN's vmess JSON, version 2. Generators write some
// fields as numbers and some as strings, so each one takes either.
type vmessShare struct {
	PS   jsonText `json:"ps"`
	Add  jsonText `json:"add"`
	Port jsonText `json:"port"`
	ID   jsonText `json:"id"`
	Scy  jsonText `json:"scy"`
	Net  jsonText `json:"net"`
	Type jsonText `json:"type"`
	Host jsonText `json:"host"`
	Path jsonText `json:"path"`
	TLS  jsonText `json:"tls"`
	SNI  jsonText `json:"sni"`
	ALPN jsonText `json:"alpn"`
	FP   jsonText `json:"fp"`
}

// jsonText is a JSON string, number or null, as text.
type jsonText string

func (t *jsonText) UnmarshalJSON(data []byte) error {
	data = bytes.TrimSpace(data)
	switch {
	case bytes.Equal(data, []byte("null")):
		*t = ""
	case len(data) > 0 && data[0] == '"':
		var s string
		if err := json.Unmarshal(data, &s); err != nil {
			return err
		}
		*t = jsonText(s)
	default:
		var n json.Number
		if err := json.Unmarshal(data, &n); err != nil {
			return err
		}
		*t = jsonText(n)
	}
	return nil
}

// fromVMessJSON reads v2rayN's JSON form into the field names of the URI
// form. v2rayN's description of the vmess share link gives each field one
// meaning per transport (net):
//
//   - type is the header type of tcp and kcp. No other transport has one.
//   - host is the Host of tcp's http header, a comma-separated list, and
//     the Host of a ws request. httpupgrade and xhttp send the same Host as
//     ws, so they read it the same way. kcp and grpc have none.
//   - path is the path of a ws request (and of httpupgrade and xhttp), the
//     seed of kcp, and the service name of grpc. For tcp's http header it is
//     the request path.
//
// grpc gets nothing but its service name: the description gives it no mode
// and no authority, so the mode stays the core's default and the authority
// empty. scy, the cipher, is "auto" when missing.
func fromVMessJSON(text []byte) (*Link, error) {
	var v vmessShare
	if err := json.Unmarshal(text, &v); err != nil {
		return nil, invalid("the base64 text is not a vmess JSON object")
	}
	address, err := serverAddress(strings.Trim(strings.TrimSpace(string(v.Add)), "[]"))
	if err != nil {
		return nil, err
	}
	port, err := serverPort(strings.TrimSpace(string(v.Port)))
	if err != nil {
		return nil, err
	}
	id := strings.TrimSpace(string(v.ID))
	if id == "" {
		return nil, invalid("no user id")
	}

	fields := map[string]string{
		"type": string(v.Net),
		"sni":  string(v.SNI),
		"alpn": string(v.ALPN),
		"fp":   string(v.FP),
	}
	host, path := string(v.Host), string(v.Path)
	switch transports[string(v.Net)].network {
	case "grpc":
		fields["serviceName"] = path
	case "kcp":
		fields["headerType"] = string(v.Type)
		fields["seed"] = path
	case "tcp":
		fields["headerType"] = string(v.Type)
		fields["host"] = host
		fields["path"] = path
	default:
		fields["host"] = host
		fields["path"] = path
	}
	return &Link{
		Protocol:   VMess,
		Remarks:    string(v.PS),
		Address:    address,
		Port:       port,
		ID:         id,
		Encryption: cmp.Or(string(v.Scy), "auto"),
		security:   string(v.TLS),
		params:     fields,
	}, nil
}

// parseTrojan reads trojan://password@host:port?query#name. A trojan
// server speaks TLS, so a link that names no security gets TLS; one that
// names another value gets that. The query is optional.
//
// The security is read in any case and without white space around it, so
// "TLS" and " tls" are TLS. Android's Xray reads "TLS" as TLS, and the app
// and the backend check a shared trojan link's security this way before
// they list it. Read as written, such a link was dialled without TLS.
func parseTrojan(raw string) (*Link, error) {
	s, err := readURL(raw)
	if err != nil {
		return nil, err
	}
	password := userText(s.user)
	if password == "" {
		return nil, invalid("no password")
	}
	security := strings.ToLower(strings.TrimFunc(s.query["security"], blank))
	if security == "" {
		security = "tls"
	}
	return &Link{
		Protocol: Trojan, Remarks: s.remarks, Address: s.address, Port: s.port,
		Password: password, security: security, params: s.query,
	}, nil
}

// blank is the white space the app's check strips from a trojan link's
// security (SharedLink.plain): Unicode white space, the separators
// U+001C to U+001F, which Python's strip takes too, and U+FEFF.
func blank(r rune) bool {
	return unicode.IsSpace(r) || r >= 0x1c && r <= 0x1f || r == 0xfeff
}

// parseShadowsocks reads an ss link in either form:
//
//   - SIP002: ss://userinfo@host:port[/][?query][#name]. The user info is
//     method:password, percent-encoded, or that text in base64url.
//   - The older form: ss://base64(method:password@host:port)[#name].
//
// The query may carry a SIP003 plugin (obfsPlugin) and the vless transport
// fields.
func parseShadowsocks(rest string) (*Link, error) {
	rest, fragment, _ := strings.Cut(rest, "#")
	remarks, err := url.PathUnescape(fragment)
	if err != nil {
		return nil, invalid("a percent escape is malformed")
	}
	main, rawQuery, _ := strings.Cut(rest, "?")
	query, err := readQuery(rawQuery)
	if err != nil {
		return nil, err
	}

	var userinfo, server string
	if at := strings.LastIndex(main, "@"); at >= 0 {
		// SIP002 puts a "/" before the query when a plugin follows.
		userinfo, server = main[:at], strings.TrimSuffix(main[at+1:], "/")
		if userinfo, err = url.PathUnescape(userinfo); err != nil {
			return nil, invalid("a percent escape is malformed")
		}
		// Base64 has no ":", and method:password always has one.
		if !strings.Contains(userinfo, ":") {
			text, ok := decodeBase64(userinfo)
			if !ok {
				return nil, invalid("the user info is neither method:password nor base64")
			}
			userinfo = string(text)
		}
	} else {
		text, ok := decodeBase64(main)
		if !ok {
			return nil, invalid("neither SIP002 nor base64")
		}
		at := strings.LastIndex(string(text), "@")
		if at < 0 {
			return nil, invalid("no server")
		}
		userinfo, server = string(text[:at]), string(text[at+1:])
	}
	method, password, _ := strings.Cut(userinfo, ":")
	if method == "" || password == "" {
		return nil, invalid("no method or no password")
	}
	if !ssMethods[strings.ToLower(method)] {
		return nil, invalid("a cipher Xray-core does not have")
	}
	address, port, err := hostPort(server)
	if err != nil {
		return nil, err
	}
	if plugin := query["plugin"]; plugin != "" {
		if err := obfsPlugin(query, plugin); err != nil {
			return nil, err
		}
	}
	return &Link{
		Protocol: Shadowsocks, Remarks: remarks, Address: address, Port: port,
		Method: method, Password: password, security: query["security"], params: query,
	}, nil
}

// ssMethods are the ciphers the pinned core's Shadowsocks outbound takes
// (infra/conf/shadowsocks.go). It refuses the whole configuration over any
// other, so such a door is refused here instead. ss2022.go adds the
// Shadowsocks 2022 methods in every build but the iOS one.
var ssMethods = map[string]bool{
	"aes-128-gcm": true, "aes-256-gcm": true,
	"chacha20-poly1305": true, "chacha20-ietf-poly1305": true,
	"xchacha20-poly1305": true, "xchacha20-ietf-poly1305": true,
}

// obfsPlugin handles the SIP003 plugin a Shadowsocks link names. A plugin is
// a program that runs beside the client and wraps its traffic, and the
// server expects that wrapping, so a door cannot be reached without its
// plugin. The core runs no plugin program. It can only send what one plugin
// sends: simple-obfs in http mode opens each connection with an HTTP
// request, which is the tcp transport's http header. Such a link is written
// as that header, from simple-obfs's own options: obfs-host is the request's
// Host and obfs-uri its path ("/" when missing). Every other plugin, and
// simple-obfs in tls mode or over another transport, refuses the link, so
// it is never dialled without the wrapping its server needs.
func obfsPlugin(query map[string]string, plugin string) error {
	name, opts := pluginOptions(plugin)
	if name != "simple-obfs" && name != "obfs-local" {
		return invalid("a plugin the core cannot run")
	}
	if opts["obfs"] != "http" {
		return invalid("a simple-obfs mode the core cannot send")
	}
	if transports[query["type"]].network != "tcp" {
		return invalid("simple-obfs on a transport other than tcp")
	}
	query["type"] = "tcp"
	query["headerType"] = "http"
	query["host"] = opts["obfs-host"]
	query["path"] = cmp.Or(opts["obfs-uri"], "/")
	return nil
}

// pluginOptions reads a SIP003 plugin value, "name;key=value;...", in which
// a backslash escapes the character after it.
func pluginOptions(s string) (string, map[string]string) {
	var fields []string
	var cur strings.Builder
	escaped := false
	for _, r := range s {
		switch {
		case escaped:
			cur.WriteRune(r)
			escaped = false
		case r == '\\':
			escaped = true
		case r == ';':
			fields = append(fields, cur.String())
			cur.Reset()
		default:
			cur.WriteRune(r)
		}
	}
	fields = append(fields, cur.String())
	opts := map[string]string{}
	for _, f := range fields[1:] {
		k, v, _ := strings.Cut(f, "=")
		opts[strings.TrimSpace(k)] = strings.TrimSpace(v)
	}
	return strings.TrimSpace(fields[0]), opts
}
