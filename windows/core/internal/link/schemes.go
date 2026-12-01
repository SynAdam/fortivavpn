package link

import (
	"bytes"
	"encoding/json"
	"net/url"
	"strings"
)

// parseVLESS reads vless://id@host:port?query#name. A link with no query
// fields is refused (errCutShort). The encryption is "none" unless the link
// names another.
func parseVLESS(raw string) (*Link, error) {
	s, err := readURL(raw)
	if err != nil {
		return nil, err
	}
	if len(s.query) == 0 {
		return nil, errCutShort
	}
	id := userText(s.user)
	if id == "" {
		return nil, invalid("no user id")
	}
	encryption := s.query["encryption"]
	if encryption == "" {
		encryption = "none"
	}
	return &Link{
		Protocol: VLESS, Remarks: s.remarks, Address: s.address, Port: s.port,
		ID: id, Encryption: encryption, Flow: s.query["flow"],
		security: s.query["security"], params: s.query,
	}, nil
}

// errCutShort refuses a vless or vmess URI link with no query fields. The
// share-link format gives every field a default, so such a link could be
// read. But a link with no fields is usually one that was cut short when it
// was copied, and the defaults would then stand in for the fields it lost.
var errCutShort = invalid("no query fields; a link with none is usually cut short")

// parseVMess reads a vmess link. When the text after the scheme (up to an
// optional #name) is base64, it is v2rayN's JSON form; otherwise it is the
// URI form, shaped like a vless link, whose "encryption" is the cipher. A
// URI-form link with no query fields is refused (errCutShort).
func parseVMess(raw, rest string) (*Link, error) {
	body, _, _ := strings.Cut(rest, "#")
	if text, ok := decodeBase64(body); ok {
		return vmessFromJSON(text)
	}
	s, err := readURL(raw)
	if err != nil {
		return nil, err
	}
	if len(s.query) == 0 {
		return nil, errCutShort
	}
	id := userText(s.user)
	if id == "" {
		return nil, invalid("no user id")
	}
	cipher := s.query["encryption"]
	if cipher == "" {
		cipher = "auto"
	}
	return &Link{
		Protocol: VMess, Remarks: s.remarks, Address: s.address, Port: s.port,
		ID: id, Encryption: cipher, security: s.query["security"], params: s.query,
	}, nil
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

// vmessFromJSON reads the JSON form. Its fields map onto the query names
// the other links use. host and path mean what the transport (net) makes
// them, as v2rayN's format says: the Host header and path for tcp's http
// header, ws, httpupgrade and xhttp; for kcp, type is the header and path
// the seed; for grpc, path is the service name, host the authority and type
// the mode.
func vmessFromJSON(text []byte) (*Link, error) {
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
	cipher := string(v.Scy)
	if cipher == "" {
		cipher = "auto"
	}
	network, host, path := string(v.Net), string(v.Host), string(v.Path)
	q := map[string]string{
		"type": network, "host": host, "path": path,
		"sni": string(v.SNI), "alpn": string(v.ALPN), "fp": string(v.FP),
	}
	switch network {
	case "", "tcp", "raw":
		q["headerType"] = string(v.Type)
	case "kcp", "mkcp":
		q["headerType"] = string(v.Type)
		q["seed"] = path
	case "grpc":
		q["serviceName"] = path
		q["authority"] = host
		q["mode"] = string(v.Type)
	}
	return &Link{
		Protocol: VMess, Remarks: string(v.PS), Address: address, Port: port,
		ID: id, Encryption: cipher, security: string(v.TLS), params: q,
	}, nil
}

// parseTrojan reads trojan://password@host:port?query#name. A trojan
// server speaks TLS, so a link that names no security gets TLS; one that
// names another value gets that. The query is optional.
func parseTrojan(raw string) (*Link, error) {
	s, err := readURL(raw)
	if err != nil {
		return nil, err
	}
	password := userText(s.user)
	if password == "" {
		return nil, invalid("no password")
	}
	security := s.query["security"]
	if security == "" {
		security = "tls"
	}
	return &Link{
		Protocol: Trojan, Remarks: s.remarks, Address: s.address, Port: s.port,
		Password: password, security: security, params: s.query,
	}, nil
}

// parseShadowsocks reads an ss link in either form:
//
//   - SIP002: ss://userinfo@host:port[/][?query][#name]. The user info is
//     method:password, percent-encoded, or that text in base64url.
//   - The older form: ss://base64(method:password@host:port)[#name].
//
// The query may carry a SIP003 plugin and the vless transport fields. Only
// the simple-obfs plugin in its http mode is read, as the tcp http header
// it amounts to; any other plugin is left out and the door dialled plain.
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
		applyPlugin(query, plugin)
	}
	return &Link{
		Protocol: Shadowsocks, Remarks: remarks, Address: address, Port: port,
		Method: method, Password: password, security: query["security"], params: query,
	}, nil
}

// ssMethods are the ciphers the pinned core's Shadowsocks outbound takes
// (infra/conf/shadowsocks.go). It refuses the whole configuration over any
// other, so such a door is refused here instead.
var ssMethods = map[string]bool{
	"aes-128-gcm": true, "aes-256-gcm": true,
	"chacha20-poly1305": true, "chacha20-ietf-poly1305": true,
	"xchacha20-poly1305": true, "xchacha20-ietf-poly1305": true,
	"2022-blake3-aes-128-gcm": true, "2022-blake3-aes-256-gcm": true,
	"2022-blake3-chacha20-poly1305": true,
}

// applyPlugin turns the simple-obfs plugin in http mode into the tcp http
// header the core sends in its place: the plugin's obfs-host as the Host,
// and its obfs-uri as the path, if any. A plugin on any other transport is
// left out.
func applyPlugin(query map[string]string, plugin string) {
	name, opts := pluginOptions(plugin)
	if (name != "obfs-local" && name != "simple-obfs") || opts["obfs"] != "http" {
		return
	}
	switch query["type"] {
	case "", "tcp", "raw":
	default:
		return
	}
	// obfs-uri is simple-obfs's own option for the request path. Some links
	// write it as path, which is read only when obfs-uri is missing; the
	// parity input ss.obfs-http-path is such a link.
	path := opts["obfs-uri"]
	if path == "" {
		path = opts["path"]
	}
	query["type"] = "tcp"
	query["headerType"] = "http"
	query["host"] = opts["obfs-host"]
	query["path"] = path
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
