package link

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/netip"
	"regexp"
	"slices"
	"strings"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// Outbound returns the Xray outbound for the link, tagged tag.
func (l *Link) Outbound(tag string) (*xray.Outbound, error) {
	return l.outbound(tag, l.Address)
}

// OutboundAt is Outbound for a link whose server name the caller has
// looked up: the outbound dials addr. The name still gives the TLS server
// name and the plain HTTP Host, as when the core looks the name up itself.
func (l *Link) OutboundAt(tag string, addr netip.Addr) (*xray.Outbound, error) {
	return l.outbound(tag, addr.String())
}

// outbound writes the link as an outbound that dials dial: the protocol's
// settings for the one server, then the transport, then the security layer
// over it.
func (l *Link) outbound(tag, dial string) (*xray.Outbound, error) {
	settings, err := l.server(dial)
	if err != nil {
		return nil, err
	}
	stream, err := l.transport()
	if err != nil {
		return nil, err
	}
	if err := l.secure(stream); err != nil {
		return nil, err
	}
	return &xray.Outbound{Tag: tag, Protocol: l.Protocol, Settings: settings, StreamSettings: stream}, nil
}

// server is the protocol's settings for the link's server at dial, with
// the link's credentials. No user level is written, so the core's default,
// 0, applies. A level only picks a policy, and Fortiva's configurations set
// no policy for any level.
func (l *Link) server(dial string) (any, error) {
	switch l.Protocol {
	case VLESS:
		user := xray.VLESSUser{ID: l.ID, Encryption: l.Encryption, Flow: l.Flow}
		return xray.VLESSSettings{Vnext: []xray.VLESSServer{{Address: dial, Port: l.Port, Users: []xray.VLESSUser{user}}}}, nil
	case VMess:
		user := xray.VMessUser{ID: l.ID, Security: l.Encryption}
		return xray.VMessSettings{Vnext: []xray.VMessServer{{Address: dial, Port: l.Port, Users: []xray.VMessUser{user}}}}, nil
	case Trojan:
		return xray.TrojanSettings{Servers: []xray.TrojanServer{{Address: dial, Port: l.Port, Password: l.Password}}}, nil
	case Shadowsocks:
		return xray.ShadowsocksSettings{Servers: []xray.ShadowsocksServer{{
			Address: dial, Port: l.Port, Method: l.Method, Password: l.Password,
		}}}, nil
	}
	return nil, invalid("no outbound for this protocol")
}

// removedTransports are the transports the pinned core no longer has. A
// link that names one is refused, so a standby door is left out instead of
// failing the whole configuration.
var removedTransports = map[string]bool{"h2": true, "h3": true, "http": true, "quic": true}

// transportKind is a transport a link may name: the core's name for it, and
// the function that writes its settings from the link's fields.
type transportKind struct {
	network  string
	settings func(l *Link, stream *xray.StreamSettings) error
}

// transports maps each value of a link's type field to its transport. An
// empty type is tcp, the share-link format's default. raw is the core's
// newer name for tcp, splithttp is xhttp's old name, and mkcp and websocket
// are the longer names some generators write.
var transports = map[string]transportKind{
	"":            {"tcp", (*Link).tcpStream},
	"grpc":        {"grpc", (*Link).grpcStream},
	"httpupgrade": {"httpupgrade", (*Link).httpUpgradeStream},
	"kcp":         {"kcp", (*Link).kcpStream},
	"mkcp":        {"kcp", (*Link).kcpStream},
	"raw":         {"tcp", (*Link).tcpStream},
	"splithttp":   {"xhttp", (*Link).xhttpStream},
	"tcp":         {"tcp", (*Link).tcpStream},
	"websocket":   {"ws", (*Link).wsStream},
	"ws":          {"ws", (*Link).wsStream},
	"xhttp":       {"xhttp", (*Link).xhttpStream},
}

// transport writes the stream's network and its settings, from the link's
// type and the fields that type reads (the share-link format's names).
func (l *Link) transport() (*xray.StreamSettings, error) {
	t := l.params["type"]
	if removedTransports[t] {
		return nil, invalid("the %s transport, which Xray-core removed", t)
	}
	kind, ok := transports[t]
	if !ok {
		return nil, invalid("a transport the app does not know")
	}
	stream := &xray.StreamSettings{Network: kind.network}
	if err := kind.settings(l, stream); err != nil {
		return nil, err
	}
	return stream, nil
}

// tcpStream writes a tcp stream. A headerType of http makes each
// connection open with an HTTP/1.1 request, Xray's tcp "http" header. Its
// path is the link's path, read as one path because a comma is a legal
// character in a URL path, and "/" when the link has none. Its Host is the
// link's host, a comma-separated list in v2rayN's description of the vmess
// link; the core picks one of them for each connection.
func (l *Link) tcpStream(stream *xray.StreamSettings) error {
	header := xray.TCPHeader{Type: "none"}
	if l.params["headerType"] == "http" {
		path := orSlash(l.params["path"])
		header = xray.TCPHeader{Type: "http", Request: httpHeaderRequest([]string{path}, listOf(l.params["host"]))}
	}
	stream.TCPSettings = &xray.TCPSettings{Header: header}
	return nil
}

// grpcStream writes a gRPC stream from discussion 716's fields: the service
// name, the authority, and the mode, where "multi" turns multi mode on and
// anything else leaves the default, "gun". No keepalive is set: nothing in
// the share link asks for one, and the core then sends no keepalive pings,
// its own default.
func (l *Link) grpcStream(stream *xray.StreamSettings) error {
	stream.GRPCSettings = &xray.GRPCSettings{
		ServiceName: l.params["serviceName"],
		Authority:   l.params["authority"],
		MultiMode:   l.params["mode"] == "multi",
	}
	return nil
}

// kcpStream writes an mKCP stream. The share links set no mKCP tuning, so
// none is written and the core's defaults apply. The pinned core no longer
// reads a header or a seed in kcpSettings, and refuses a configuration that
// sets either; the framing they named goes in the stream's UDP masks
// (kcpMasks).
func (l *Link) kcpStream(stream *xray.StreamSettings) error {
	masks, err := kcpMasks(l.params["headerType"], l.params["seed"], l.params["host"])
	if err != nil {
		return err
	}
	finalMask, err := json.Marshal(map[string]any{"udp": masks})
	if err != nil {
		return invalid("kcp: %v", err)
	}
	stream.FinalMask = finalMask
	return nil
}

func (l *Link) httpUpgradeStream(stream *xray.StreamSettings) error {
	stream.HTTPUpgradeSettings = &xray.HTTPUpgradeSettings{Path: orSlash(l.params["path"]), Host: l.plainHost()}
	return nil
}

// kcpHeaders maps the mKCP header types the old core read to the names the
// "mkcp-legacy" mask gives them. "wechat" is the same header as
// "wechat-video".
var kcpHeaders = map[string]string{
	"srtp": "srtp", "utp": "utp", "wechat-video": "wechat", "wechat": "wechat",
	"dtls": "dtls", "wireguard": "wireguard", "dns": "dns",
}

// kcpMasks returns the UDP masks that frame a kcp door as a server on an
// older core expects (KcpMask.kt on Android).
//
// Without a mask the pinned core sends bare mKCP. The old framing is the
// "mkcp-legacy" mask (infra/conf/transport_finalmask.go, MkcpLegacy): the
// old checksum and XOR with no seed, AES-128-GCM keyed by the seed with
// one, and the header when the link names one. The first mask is the
// innermost (finalmask.go wraps them in reverse), so the seal goes first and
// the header second, which puts the header first on the wire, as the old
// core wrote it (kcp/io.go). domain is the name a dns header asks for. A
// header type the core does not know is refused.
func kcpMasks(headerType, seed, domain string) ([]any, error) {
	masks := []any{legacyMask("", seed)}
	headerType = strings.ToLower(strings.TrimSpace(headerType))
	if headerType == "" || headerType == "none" {
		return masks, nil
	}
	name, ok := kcpHeaders[headerType]
	if !ok {
		return nil, invalid("the core has no mKCP header %q", headerType)
	}
	value := ""
	if name == "dns" {
		value = domain
	}
	return append(masks, legacyMask(name, value)), nil
}

func legacyMask(header, value string) map[string]any {
	mask := map[string]any{"type": "mkcp-legacy"}
	settings := map[string]string{}
	if header != "" {
		settings["header"] = header
	}
	if value != "" {
		settings["value"] = value
	}
	if len(settings) > 0 {
		mask["settings"] = settings
	}
	return mask
}

func (l *Link) wsStream(stream *xray.StreamSettings) error {
	ws := &xray.WSSettings{Path: orSlash(l.params["path"])}
	if h := l.plainHost(); h != "" {
		ws.Headers = map[string]string{"Host": h}
	}
	stream.WSSettings = ws
	return nil
}

func (l *Link) xhttpStream(stream *xray.StreamSettings) error {
	q := l.params
	extra, err := xhttpExtra(q["extra"])
	if err != nil {
		return err
	}
	stream.XHTTPSettings = &xray.XHTTPSettings{Path: orSlash(q["path"]), Host: l.plainHost(), Mode: q["mode"], Extra: extra}
	return nil
}

// plainHost is the HTTP Host of a ws, httpupgrade or xhttp door. A door
// without TLS and without a host of its own sends the address it dials,
// which for a door with a name is that name. The tunnel dials the door's
// looked-up address instead (config.door), so the name is written in here,
// or a CDN in front of the door would get an address for a Host.
func (l *Link) plainHost() string {
	host := l.params["host"]
	if host == "" && l.security != "tls" && l.security != "reality" && isDomainName(l.Address) {
		return l.Address
	}
	return host
}

// secure writes the security layer: TLS or REALITY, or nothing for a link
// that names none or a value the core does not know.
func (l *Link) secure(stream *xray.StreamSettings) error {
	q := l.params
	switch l.security {
	case "reality":
		if q["pbk"] == "" {
			return invalid("reality without a public key")
		}
		stream.Security = "reality"
		stream.RealitySettings = &xray.RealitySettings{
			ServerName:  l.tlsName(),
			Fingerprint: q["fp"],
			PublicKey:   q["pbk"],
			ShortID:     q["sid"],
			SpiderX:     q["spx"],
		}
	case "tls":
		// allowInsecure=1 is not passed on: the core removed it and refuses
		// the whole configuration over it. The door is dialled with its
		// certificate checked, as on Android, which works whenever the
		// certificate is valid.
		alpn := listOf(q["alpn"])
		if stream.Network == "ws" {
			// An h2 ALPN breaks the WebSocket upgrade, which needs HTTP/1.1.
			alpn = slices.DeleteFunc(alpn, func(p string) bool { return p == "h2" })
		}
		stream.Security = "tls"
		stream.TLSSettings = &xray.TLSSettings{
			ServerName:  l.tlsName(),
			Fingerprint: q["fp"],
			ALPN:        alpn,
			// Encrypted Client Hello, from the link's ech parameter.
			ECHConfigList: strings.TrimSpace(q["ech"]),
			// The link's cipher suites (cs), which Go's own TLS
			// (fingerprint "unsafe") offers, with the finalmask below.
			CipherSuites: strings.TrimSpace(q["cs"]),
		}
		if fm := q["fm"]; fm != "" {
			mask, err := finalMask(fm)
			if err != nil {
				return err
			}
			if stream.FinalMask, err = withMasks(stream.FinalMask, mask); err != nil {
				return err
			}
		} else if split := fragmentMask(q["fragment"]); split != nil && stream.Network != "kcp" {
			// A finalmask already cuts the hello its own way, so only a link
			// without one is split here. A kcp door runs over UDP and is
			// never split, as on Android, where its own masks count as one.
			stream.FinalMask = split
		}
	}
	return nil
}

// withMasks adds the link's finalmask to own, the masks the transport
// already wrote (a kcp door's framing). In each list the transport's masks
// stay first, so they stay the innermost. With no masks of the
// transport's own, the link's finalmask is used as it came.
func withMasks(own, link json.RawMessage) (json.RawMessage, error) {
	if len(own) == 0 {
		return link, nil
	}
	var mine, theirs map[string][]json.RawMessage
	if err := json.Unmarshal(own, &mine); err != nil {
		return nil, invalid("fm: %v", err)
	}
	if err := json.Unmarshal(link, &theirs); err != nil {
		return nil, invalid("fm: %v", err)
	}
	for kind, masks := range theirs {
		mine[kind] = append(mine[kind], masks...)
	}
	out, err := json.Marshal(mine)
	if err != nil {
		return nil, invalid("fm: %v", err)
	}
	return out, nil
}

// tlsName is the server name the TLS or REALITY handshake sends, and the
// name the certificate is checked against. It is the first of these that is
// a domain name, or "" when none is:
//
//  1. The link's sni.
//  2. The Host of the HTTP request a ws, httpupgrade or xhttp door sends
//     (requestHost). The reason is a TLS door behind a CDN: the CDN routes
//     such a request by its Host, so the door can be dialled at a CDN
//     address with its own name only in that Host, and the CDN then
//     answers with the certificate for that name. Other transports have no
//     Host that a CDN routes by, so this step skips them. A REALITY door
//     cannot sit behind a CDN, because a CDN ends the TLS itself. Fortiva
//     uses the same step for REALITY by choice, so that the server name a
//     link gets does not depend on whether its security is tls or reality.
//  3. The server the link dials, which is what discussion 716 reuses when
//     sni is missing.
//
// An sni is taken as it is. An IP address is no server name: with "" the
// core sends none and checks the certificate against the address it dials.
func (l *Link) tlsName() string {
	if sni := l.params["sni"]; sni != "" {
		return sni
	}
	if host := l.requestHost(); isDomainName(host) {
		return host
	}
	if isDomainName(l.Address) {
		return l.Address
	}
	return ""
}

// requestHost is the link's host for the transports whose HTTP request
// carries it as the Host a CDN routes by: ws, httpupgrade and xhttp. Every
// other transport gives "": the Host of tcp's http header is a disguise
// that no CDN routes by, and mKCP and gRPC define no host field.
func (l *Link) requestHost() string {
	switch l.Network() {
	case "ws", "httpupgrade", "xhttp":
		return l.params["host"]
	}
	return ""
}

// httpHeaderRequest is the request a tcp door with headerType=http sends.
// Android sends a phone's browser; a PC sends a PC's.
func httpHeaderRequest(paths, hosts []string) *xray.TCPRequest {
	if len(paths) == 0 {
		paths = []string{"/"}
	}
	headers := map[string]any{
		"User-Agent":      []string{"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36"},
		"Accept-Encoding": []string{"gzip, deflate"},
		"Connection":      []string{"keep-alive"},
		"Pragma":          "no-cache",
	}
	if len(hosts) > 0 {
		headers["Host"] = hosts
	}
	return &xray.TCPRequest{Version: "1.1", Method: "GET", Path: paths, Headers: headers}
}

func orSlash(path string) string {
	if path == "" {
		return "/"
	}
	return path
}

var fragmentRange = regexp.MustCompile(`^\d{1,4}(-\d{1,4})?$`)

// fragmentMask reads a link's fragment parameter, "tlshello,<lengths>,
// <gaps>" such as "tlshello,10-20,1-2" (TlsFragment.parse on Android), and
// returns the finalmask that splits the door's TLS hello that way. Anything
// else, "off" included, means no split.
//
// Android splits the hello in a separate freedom outbound that the door
// dials through (sockopt.dialerProxy). The core looks a dialerProxy up in a
// table shared by the whole process, which the instance started last owns;
// on Windows the tunnel and the door checks share a process, so after a
// check the tunnel's doors would dial through the check's splitter, closed by
// then. The finalmask "fragment" mask is the same splitter
// (proxy/freedom.FragmentWriter, generalised), applied below TLS to the
// door's own connection, and needs no table.
func fragmentMask(value string) json.RawMessage {
	lengths, gaps, ok := HelloSplit(value)
	if !ok {
		return nil
	}
	mask, _ := json.Marshal(map[string]any{"tcp": []any{map[string]any{
		"type": "fragment",
		"settings": map[string]string{
			"packets": "tlshello",
			"length":  lengths,
			"delay":   gaps,
		},
	}}})
	return mask
}

// HelloSplit reads a TLS hello split written as a link's fragment
// parameter, "tlshello,<lengths>,<gaps>" such as "tlshello,10-20,1-2", and
// returns its lengths and gaps. ok is false for anything else, "off" and ""
// included. The app sends its own split with every door check in the same
// form (TlsFragment.spec in lib/utils/tls_fragment.dart).
func HelloSplit(value string) (lengths, gaps string, ok bool) {
	if value == "" {
		return "", "", false
	}
	parts := strings.Split(value, ",")
	for i := range parts {
		parts[i] = strings.TrimSpace(parts[i])
	}
	if len(parts) != 3 || parts[0] != "tlshello" ||
		!fragmentRange.MatchString(parts[1]) || !fragmentRange.MatchString(parts[2]) {
		return "", "", false
	}
	// The core refuses a length range with an end at 0 ("last lengths
	// entry min can't be 0", after it puts the two ends in order), and with
	// it the whole configuration. Android leaves such a split out
	// (TlsFragment.parse), and so does this: the hello is sent whole.
	for _, end := range strings.Split(parts[1], "-") {
		if strings.TrimLeft(end, "0") == "" {
			return "", "", false
		}
	}
	return parts[1], parts[2], true
}

// finalMask checks a link's fm parameter. Fortiva sends exactly one kind:
// TCP masks of type "fragment" (TlsFragment.ffMask in
// lib/utils/tls_fragment.dart, and links from the backend). Anything else
// is refused rather than handed to a core that runs as SYSTEM: the
// finalmask types include raw ICMP and DNS transports that have no business
// in a door.
func finalMask(raw string) (json.RawMessage, error) {
	var mask struct {
		TCP []struct {
			Type     string          `json:"type"`
			Settings json.RawMessage `json:"settings"`
		} `json:"tcp"`
	}
	if err := strictUnmarshal([]byte(raw), &mask); err != nil {
		return nil, invalid("fm: %v", err)
	}
	if len(mask.TCP) == 0 {
		return nil, invalid("fm: no tcp masks")
	}
	for i, m := range mask.TCP {
		if m.Type != "fragment" {
			return nil, invalid("fm: mask %d has type %q, only fragment is allowed", i, m.Type)
		}
		var settings struct {
			Packets  string          `json:"packets"`
			Length   json.RawMessage `json:"length"`
			Delay    json.RawMessage `json:"delay"`
			Lengths  json.RawMessage `json:"lengths"`
			Delays   json.RawMessage `json:"delays"`
			MaxSplit json.RawMessage `json:"maxSplit"`
		}
		if err := strictUnmarshal(m.Settings, &settings); err != nil {
			return nil, invalid("fm: mask %d: %v", i, err)
		}
	}
	return json.RawMessage(raw), nil
}

// xhttpAllowed lists what an xhttp door's extra may set: the transport's own
// shaping fields, and a downloadSettings stream for a split download path.
// Anything else, TLS key logs and certificate files in particular, is a file
// path a core running as SYSTEM would open on the link's say-so.
var xhttpAllowed = map[string]bool{
	"host": true, "path": true, "mode": true, "headers": true,
	"xPaddingBytes": true, "xPaddingObfsMode": true, "xPaddingKey": true,
	"xPaddingHeader": true, "xPaddingPlacement": true, "xPaddingMethod": true,
	"uplinkHTTPMethod": true, "sessionIDPlacement": true, "sessionIDKey": true,
	"sessionIDTable": true, "sessionIDLength": true, "seqPlacement": true,
	"seqKey": true, "uplinkDataPlacement": true, "uplinkDataKey": true,
	"uplinkChunkSize": true, "noGRPCHeader": true, "noSSEHeader": true,
	"scMaxEachPostBytes": true, "scMinPostsIntervalMs": true,
	"scMaxBufferedPosts": true, "scStreamUpServerSecs": true, "xmux": true,
	"downloadSettings": true,
}

// downloadAllowed lists what downloadSettings may hold, and tlsAllowed and
// realityAllowed what its security settings may.
var (
	downloadAllowed = map[string]bool{
		"address": true, "port": true, "network": true, "security": true,
		"tlsSettings": true, "realitySettings": true, "xhttpSettings": true,
		"splithttpSettings": true,
	}
	tlsAllowed = map[string]bool{
		"serverName": true, "alpn": true, "fingerprint": true,
		"allowInsecure": true, "echConfigList": true, "cipherSuites": true,
	}
	realityAllowed = map[string]bool{
		"serverName": true, "fingerprint": true, "publicKey": true,
		"password": true, "shortId": true, "spiderX": true,
	}
)

// xhttpExtra checks an xhttp door's extra parameter. Android drops extra
// that is not a JSON object; here it is refused, along with any key outside
// the lists above, so a bad door is reported instead of half-applied.
func xhttpExtra(raw string) (json.RawMessage, error) {
	if raw == "" {
		return nil, nil
	}
	var extra map[string]json.RawMessage
	if err := json.Unmarshal([]byte(raw), &extra); err != nil {
		return nil, invalid("extra: %v", err)
	}
	if err := checkXHTTP(extra); err != nil {
		return nil, invalid("extra: %v", err)
	}
	return json.RawMessage(raw), nil
}

func checkXHTTP(fields map[string]json.RawMessage) error {
	for key, value := range fields {
		if !xhttpAllowed[key] {
			return &keyError{key}
		}
		if key == "downloadSettings" {
			if err := checkDownload(value); err != nil {
				return err
			}
		}
	}
	return nil
}

func checkDownload(raw json.RawMessage) error {
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(raw, &fields); err != nil {
		return err
	}
	for key, value := range fields {
		if !downloadAllowed[key] {
			return &keyError{"downloadSettings." + key}
		}
		var allowed map[string]bool
		switch key {
		case "tlsSettings":
			allowed = tlsAllowed
		case "realitySettings":
			allowed = realityAllowed
		case "xhttpSettings", "splithttpSettings":
			var nested map[string]json.RawMessage
			if err := json.Unmarshal(value, &nested); err != nil {
				return err
			}
			if _, ok := nested["downloadSettings"]; ok {
				return &keyError{"downloadSettings." + key + ".downloadSettings"}
			}
			if err := checkXHTTP(nested); err != nil {
				return err
			}
			continue
		default:
			continue
		}
		var nested map[string]json.RawMessage
		if err := json.Unmarshal(value, &nested); err != nil {
			return err
		}
		for k := range nested {
			if !allowed[k] {
				return &keyError{"downloadSettings." + key + "." + k}
			}
		}
	}
	return nil
}

type keyError struct{ key string }

func (e *keyError) Error() string { return "key " + e.key + " is not allowed" }

// strictUnmarshal reads exactly one JSON value into v, with unknown fields
// refused. Text after the value is refused too: fm goes into the config as
// it came, and with text after it the config could not be written at all.
func strictUnmarshal(data []byte, v any) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		return err
	}
	if _, err := dec.Token(); err != io.EOF {
		return errors.New("text after the JSON value")
	}
	return nil
}
