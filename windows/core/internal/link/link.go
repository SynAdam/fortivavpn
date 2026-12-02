// Package link reads the share links doors are given as, and builds the
// Xray outbound each one describes.
//
// Four schemes are read, each from its public format:
//
//   - vless://id@host:port?query#name, the share link Xray-core proposes
//     (XTLS/Xray-core discussion 716). The query names the transport
//     ("type"), the security layer ("security") and their fields.
//   - vmess://, in two forms. The common one is v2rayN's: base64 of a JSON
//     object with the fields add, port, id, scy, net, type, host, path, tls,
//     sni, alpn and fp. The other is the URI form of the same proposal,
//     shaped like a vless link.
//   - trojan://password@host:port?query#name. The query uses the vless
//     field names, and the link runs over TLS unless it names another
//     security.
//   - ss://, as SIP002 (method:password in base64url or percent-encoded,
//     then @host:port, an optional plugin and the vless query fields), or
//     in the older form where the whole method:password@host:port is one
//     base64 string.
//
// Where a format leaves a choice open, the comment at that place gives
// Fortiva's choice and its reason. internal/config/parity_test.go compares
// the outbounds with the Android app's for a fixed set of links, and lists
// every difference with its reason.
//
// Errors never quote the link or any part of it that could be a credential.
package link

import (
	"encoding/base64"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"strconv"
	"strings"

	"golang.org/x/net/idna"
)

// The outbound protocols, by the names the core gives them.
const (
	VLESS       = "vless"
	VMess       = "vmess"
	Trojan      = "trojan"
	Shadowsocks = "shadowsocks"
)

// Link is one parsed share link.
type Link struct {
	// Protocol is the outbound protocol: VLESS, VMess, Trojan or
	// Shadowsocks.
	Protocol string
	// Remarks is the link's name, decoded. Only logs use it.
	Remarks string
	// Address is the server: a domain in ASCII form, or an IP address
	// without brackets.
	Address string
	Port    int
	// ID is the user id of a vless or vmess link.
	ID string
	// Encryption is a vless link's encryption, or the cipher of a vmess
	// link (its "security" in the core's settings).
	Encryption string
	// Flow is a vless link's flow.
	Flow string
	// Password is the password of a trojan or ss link.
	Password string
	// Method is the cipher of an ss link.
	Method string

	// security is the security layer: "tls", "reality", or anything else
	// for none.
	security string
	// params holds the transport and security fields by their vless query
	// names, whatever form the link had.
	params map[string]string
}

// ErrInvalid wraps every reason a link is refused.
var ErrInvalid = errors.New("invalid link")

func invalid(format string, args ...any) error {
	return fmt.Errorf("%w: %s", ErrInvalid, fmt.Sprintf(format, args...))
}

// Parse reads a share link. Surrounding white space is ignored.
func Parse(raw string) (*Link, error) {
	raw = strings.TrimSpace(raw)
	scheme, rest, ok := strings.Cut(raw, "://")
	if !ok {
		return nil, invalid("not a share link")
	}
	switch strings.ToLower(scheme) {
	case "vless":
		return fromURI(VLESS, raw, "none")
	case "vmess":
		return readVMess(raw, rest)
	case "trojan":
		return parseTrojan(raw)
	case "ss":
		return parseShadowsocks(rest)
	}
	return nil, invalid("a scheme the app does not read")
}

// Param returns a transport or security field by its vless query name,
// whatever form the link had, or "" when the link does not set it.
func (l *Link) Param(key string) string { return l.params[key] }

// Security is the link's security layer: "tls", "reality", or "" for none.
func (l *Link) Security() string {
	switch l.security {
	case "tls", "reality":
		return l.security
	}
	return ""
}

// Network is the link's transport by the name the core gives it ("tcp"
// when the link names none, "ws" for "websocket"), or the link's own word
// for one the builder refuses.
func (l *Link) Network() string {
	t := l.params["type"]
	if kind, ok := transports[t]; ok {
		return kind.network
	}
	return t
}

// IsIP reports whether the link dials an address rather than a name.
func (l *Link) IsIP() bool {
	_, err := netip.ParseAddr(l.Address)
	return err == nil
}

// shared is what every URL-shaped link has.
type shared struct {
	user    *url.Userinfo
	address string
	port    int
	query   map[string]string
	remarks string
}

// readURL reads a URL-shaped link: user info, host, port, query and name.
// Every percent escape must be well formed, in the query too.
func readURL(raw string) (*shared, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return nil, invalid("%s", urlProblem(err))
	}
	if u.Opaque != "" {
		return nil, invalid("no server after the scheme")
	}
	address, err := serverAddress(u.Hostname())
	if err != nil {
		return nil, err
	}
	port, err := serverPort(u.Port())
	if err != nil {
		return nil, err
	}
	query, err := readQuery(u.RawQuery)
	if err != nil {
		return nil, err
	}
	return &shared{user: u.User, address: address, port: port, query: query, remarks: u.Fragment}, nil
}

// urlProblem names what url.Parse refused in fixed words. Its own error
// quotes the link, and with it the user id or password.
func urlProblem(err error) string {
	var escape url.EscapeError
	var host url.InvalidHostError
	switch {
	case errors.As(err, &escape):
		return "a percent escape is malformed"
	case errors.As(err, &host):
		return "the server is malformed"
	}
	return "not a well-formed URL"
}

// readQuery reads a query string into its fields. Values are decoded as a
// form is, "+" as a space. A malformed escape refuses the link, as it would
// make the value a guess. "&amp;", which links copied out of a web page
// carry, separates fields as "&" does. A field named twice keeps its first
// value, as url.Values.Get reads it, even when that value is empty.
func readQuery(raw string) (map[string]string, error) {
	out := map[string]string{}
	raw = strings.ReplaceAll(raw, "&amp;", "&")
	for _, part := range strings.Split(raw, "&") {
		if part == "" {
			continue
		}
		k, v, _ := strings.Cut(part, "=")
		key, err := url.QueryUnescape(k)
		if err != nil {
			return nil, invalid("a percent escape in the query is malformed")
		}
		value, err := url.QueryUnescape(v)
		if err != nil {
			return nil, invalid("a percent escape in the query is malformed")
		}
		if _, named := out[key]; !named {
			out[key] = value
		}
	}
	return out, nil
}

// serverAddress checks a server's host, without brackets, and returns it in
// ASCII form.
func serverAddress(host string) (string, error) {
	if host == "" {
		return "", invalid("no server")
	}
	if addr, err := netip.ParseAddr(host); err == nil {
		if addr.Zone() != "" {
			return "", invalid("a server address with a zone")
		}
		return addr.String(), nil
	}
	if !isASCII(host) {
		ascii, err := idna.Lookup.ToASCII(host)
		if err != nil {
			return "", invalid("the server name is not a valid name")
		}
		host = ascii
	}
	for i := 0; i < len(host); i++ {
		c := host[i]
		if !(c == '-' || c == '_' || c == '.' || c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z') {
			return "", invalid("the server name is not a valid name")
		}
	}
	return host, nil
}

func serverPort(s string) (int, error) {
	port, err := strconv.Atoi(s)
	if err != nil || port < 1 || port > 65535 {
		return 0, invalid("no port, or a port out of range")
	}
	return port, nil
}

// hostPort reads "host:port", the host in brackets when it is an IPv6
// address.
func hostPort(s string) (string, int, error) {
	host, portText, err := net.SplitHostPort(s)
	if err != nil {
		return "", 0, invalid("no server and port")
	}
	address, err := serverAddress(host)
	if err != nil {
		return "", 0, err
	}
	port, err := serverPort(portText)
	if err != nil {
		return "", 0, err
	}
	return address, port, nil
}

// userText is the whole user info of a URL, decoded: the part before the
// last "@". url.Userinfo splits it at the first ":", which a password may
// hold.
func userText(u *url.Userinfo) string {
	if u == nil {
		return ""
	}
	text := u.Username()
	if password, ok := u.Password(); ok {
		text += ":" + password
	}
	return text
}

// decodeBase64 reads base64 in either alphabet, with or without padding,
// ignoring line breaks and spaces, which links wrapped in a message carry.
func decodeBase64(s string) ([]byte, bool) {
	s = strings.Map(func(r rune) rune {
		if r == '\n' || r == '\r' || r == ' ' || r == '\t' {
			return -1
		}
		return r
	}, s)
	if s == "" {
		return nil, false
	}
	for _, enc := range []*base64.Encoding{
		base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding,
	} {
		if b, err := enc.Strict().DecodeString(s); err == nil {
			return b, true
		}
	}
	return nil, false
}

// isDomainName reports whether s is a host name: not an IP address, with at
// least two labels of letters, digits, "-" and "_".
func isDomainName(s string) bool {
	if s == "" {
		return false
	}
	if _, err := netip.ParseAddr(s); err == nil {
		return false
	}
	if len(s) > 253 || !strings.Contains(s, ".") {
		return false
	}
	for _, label := range strings.Split(strings.TrimSuffix(s, "."), ".") {
		if label == "" || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for _, r := range label {
			if !(r == '-' || r == '_' || r >= '0' && r <= '9' || r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z') {
				return false
			}
		}
	}
	return true
}

func isASCII(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] >= 0x80 {
			return false
		}
	}
	return true
}

// listOf splits a comma-separated field, such as alpn or a tcp header's
// hosts, trimming each item and leaving out empty ones.
func listOf(s string) []string {
	var out []string
	for _, item := range strings.Split(s, ",") {
		if item = strings.TrimSpace(item); item != "" {
			out = append(out, item)
		}
	}
	return out
}
