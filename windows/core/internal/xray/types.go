// Package xray holds the part of Xray-core's JSON configuration that the
// Windows core writes. It is deliberately a subset: the service builds every
// configuration itself from checked input, and a field it never sets cannot
// be smuggled in. The one exception is Outbound.Raw, a backend's outbound for
// a door, which the config package checks key by key before it sets it.
package xray

import "encoding/json"

// Config is a whole Xray configuration.
type Config struct {
	Log       *Log       `json:"log,omitempty"`
	Stats     *Empty     `json:"stats,omitempty"`
	Policy    *Policy    `json:"policy,omitempty"`
	Inbounds  []Inbound  `json:"inbounds,omitempty"`
	Outbounds []Outbound `json:"outbounds"`
	Routing   *Routing   `json:"routing,omitempty"`
}

// Empty is a JSON object with nothing in it, for sections whose presence is
// the setting ("stats": {}).
type Empty struct{}

type Log struct {
	LogLevel string `json:"loglevel"`
	Access   string `json:"access,omitempty"`
}

type Policy struct {
	System PolicySystem `json:"system"`
}

type PolicySystem struct {
	StatsOutboundUplink   bool `json:"statsOutboundUplink"`
	StatsOutboundDownlink bool `json:"statsOutboundDownlink"`
}

type Inbound struct {
	Tag      string    `json:"tag"`
	Protocol string    `json:"protocol"`
	Listen   string    `json:"listen,omitempty"`
	Port     int       `json:"port"`
	Settings any       `json:"settings,omitempty"`
	Sniffing *Sniffing `json:"sniffing,omitempty"`
}

type Sniffing struct {
	Enabled      bool     `json:"enabled"`
	DestOverride []string `json:"destOverride,omitempty"`
	RouteOnly    bool     `json:"routeOnly"`
}

// TunSettings configures the "tun" inbound (proxy/tun in the core).
type TunSettings struct {
	Name                   string   `json:"name"`
	Desc                   string   `json:"desc,omitempty"`
	MTU                    uint32   `json:"mtu"`
	Gateway                []string `json:"gateway,omitempty"`
	DNS                    []string `json:"dns,omitempty"`
	AutoSystemRoutingTable []string `json:"autoSystemRoutingTable,omitempty"`
	// AutoOutboundsInterface is a pointer because the core treats "absent"
	// and "empty" differently: absent with routes means "auto", which picks
	// the physical interface by its name and address, and empty means the
	// core binds nothing and leaves it to us.
	AutoOutboundsInterface *string `json:"autoOutboundsInterface,omitempty"`
}

type SocksSettings struct {
	Auth      string `json:"auth"`
	UDP       bool   `json:"udp"`
	UserLevel int    `json:"userLevel"`
}

type Outbound struct {
	Tag            string          `json:"tag"`
	Protocol       string          `json:"protocol"`
	Settings       any             `json:"settings,omitempty"`
	StreamSettings *StreamSettings `json:"streamSettings,omitempty"`
	Mux            *Mux            `json:"mux,omitempty"`
	// Raw, when set, is the whole outbound as JSON, written in place of the
	// fields above. It holds a door's outbound as the backend wrote it,
	// which can name settings this subset does not. Only the config package
	// sets it, after checking that outbound against its own lists
	// (config/doors.go), with Tag and Protocol set to the values in it.
	Raw json.RawMessage `json:"-"`
}

// MarshalJSON writes Raw when it is set, and the typed fields otherwise.
func (o Outbound) MarshalJSON() ([]byte, error) {
	if o.Raw != nil {
		return o.Raw, nil
	}
	type typed Outbound
	return json.Marshal(typed(o))
}

type VLESSSettings struct {
	Vnext []VLESSServer `json:"vnext"`
}

type VLESSServer struct {
	Address string      `json:"address"`
	Port    int         `json:"port"`
	Users   []VLESSUser `json:"users"`
}

type VLESSUser struct {
	ID         string `json:"id"`
	Encryption string `json:"encryption"`
	Flow       string `json:"flow,omitempty"`
	Level      int    `json:"level"`
}

// VMessSettings configures a "vmess" outbound: one server, one user.
type VMessSettings struct {
	Vnext []VMessServer `json:"vnext"`
}

type VMessServer struct {
	Address string      `json:"address"`
	Port    int         `json:"port"`
	Users   []VMessUser `json:"users"`
}

// VMessUser is a vmess user. Security is the cipher ("auto" lets the core
// choose).
type VMessUser struct {
	ID       string `json:"id"`
	Security string `json:"security"`
	Level    int    `json:"level"`
}

// TrojanSettings configures a "trojan" outbound.
type TrojanSettings struct {
	Servers []TrojanServer `json:"servers"`
}

type TrojanServer struct {
	Address  string `json:"address"`
	Port     int    `json:"port"`
	Password string `json:"password"`
	Level    int    `json:"level"`
}

// ShadowsocksSettings configures a "shadowsocks" outbound.
type ShadowsocksSettings struct {
	Servers []ShadowsocksServer `json:"servers"`
}

type ShadowsocksServer struct {
	Address  string `json:"address"`
	Port     int    `json:"port"`
	Method   string `json:"method"`
	Password string `json:"password"`
	Level    int    `json:"level"`
}

// FreedomSettings is empty: "direct" dials the address it is given.
type FreedomSettings struct{}

type BlackholeSettings struct {
	Response *BlackholeResponse `json:"response,omitempty"`
}

type BlackholeResponse struct {
	Type string `json:"type"`
}

// AutoSelectSettings configures the "autoselect" outbound that
// android/core/patches/xray-autoselect.patch adds to the core.
type AutoSelectSettings struct {
	Outbounds        []string          `json:"outbounds"`
	ProbeURL         string            `json:"probeURL,omitempty"`
	FallbackProbeURL string            `json:"fallbackProbeURL,omitempty"`
	Initial          string            `json:"initial,omitempty"`
	MinDwell         string            `json:"minDwell,omitempty"`
	Exits            map[string]string `json:"exits,omitempty"`
	Penalties        map[string]int32  `json:"penalties,omitempty"`
}

type Mux struct {
	Enabled     bool `json:"enabled"`
	Concurrency int  `json:"concurrency"`
}

type StreamSettings struct {
	Network             string               `json:"network,omitempty"`
	Security            string               `json:"security,omitempty"`
	TCPSettings         *TCPSettings         `json:"tcpSettings,omitempty"`
	KCPSettings         *KCPSettings         `json:"kcpSettings,omitempty"`
	WSSettings          *WSSettings          `json:"wsSettings,omitempty"`
	HTTPUpgradeSettings *HTTPUpgradeSettings `json:"httpupgradeSettings,omitempty"`
	XHTTPSettings       *XHTTPSettings       `json:"xhttpSettings,omitempty"`
	GRPCSettings        *GRPCSettings        `json:"grpcSettings,omitempty"`
	TLSSettings         *TLSSettings         `json:"tlsSettings,omitempty"`
	RealitySettings     *RealitySettings     `json:"realitySettings,omitempty"`
	FinalMask           json.RawMessage      `json:"finalmask,omitempty"`
}

type TCPSettings struct {
	Header TCPHeader `json:"header"`
}

type TCPHeader struct {
	Type    string      `json:"type"`
	Request *TCPRequest `json:"request,omitempty"`
}

type TCPRequest struct {
	Version string         `json:"version"`
	Method  string         `json:"method"`
	Path    []string       `json:"path"`
	Headers map[string]any `json:"headers"`
}

// KCPSettings holds only what the pinned core reads. It refuses a header or
// a seed here: the framing they named is a finalmask now (link.kcpMasks).
type KCPSettings struct {
	MTU              int `json:"mtu"`
	TTI              int `json:"tti"`
	UplinkCapacity   int `json:"uplinkCapacity"`
	DownlinkCapacity int `json:"downlinkCapacity"`
}

type WSSettings struct {
	Path    string            `json:"path"`
	Headers map[string]string `json:"headers,omitempty"`
}

type HTTPUpgradeSettings struct {
	Path string `json:"path"`
	Host string `json:"host,omitempty"`
}

type XHTTPSettings struct {
	Path  string          `json:"path"`
	Host  string          `json:"host,omitempty"`
	Mode  string          `json:"mode,omitempty"`
	Extra json.RawMessage `json:"extra,omitempty"`
}

type GRPCSettings struct {
	ServiceName        string `json:"serviceName"`
	Authority          string `json:"authority,omitempty"`
	MultiMode          bool   `json:"multiMode"`
	IdleTimeout        int    `json:"idle_timeout"`
	HealthCheckTimeout int    `json:"health_check_timeout"`
}

type TLSSettings struct {
	ServerName    string   `json:"serverName,omitempty"`
	Fingerprint   string   `json:"fingerprint,omitempty"`
	ALPN          []string `json:"alpn,omitempty"`
	ECHConfigList string   `json:"echConfigList,omitempty"`
	CipherSuites  string   `json:"cipherSuites,omitempty"`
}

type RealitySettings struct {
	ServerName  string `json:"serverName,omitempty"`
	Fingerprint string `json:"fingerprint,omitempty"`
	PublicKey   string `json:"publicKey,omitempty"`
	ShortID     string `json:"shortId,omitempty"`
	SpiderX     string `json:"spiderX,omitempty"`
}

type Routing struct {
	DomainStrategy string `json:"domainStrategy"`
	Rules          []Rule `json:"rules"`
}

type Rule struct {
	Type        string   `json:"type"`
	OutboundTag string   `json:"outboundTag"`
	Domain      []string `json:"domain,omitempty"`
	IP          []string `json:"ip,omitempty"`
	Port        string   `json:"port,omitempty"`
	Network     string   `json:"network,omitempty"`
	InboundTag  []string `json:"inboundTag,omitempty"`
}
