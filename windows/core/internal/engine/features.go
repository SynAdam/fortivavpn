package engine

// The Xray-core features the engine's configurations use: the ones
// internal/config writes, from the links internal/link reads and from the
// outbounds a door entry may hold. An Xray-core feature registers itself
// with the core when its package is imported. core.New refuses a
// configuration that names a feature no package registered, and some
// registrations are only looked up when a connection is dialled.
//
// FortivaCore (windows/core/apple) imports no other feature, so this list
// is what the iOS app links in place of main/distro/all, which also brings
// Xray's command line and its configuration file loaders. The desktop
// programs in cmd/ still import main/distro/all.
//
// infra/conf, which the engine reads its configurations with, imports the
// configuration types of most other features as well. In Xray-core a
// feature's type and its registration are in one package, so those are
// registered too. The engine's tests import no other feature, so they run
// on this list (binding/features_test.go loads every configuration the
// tests build).
//
// The configurations have no "dns" section: core.New gives the core the
// system's resolver (features/dns/localdns) when none is configured.
import (
	// What infra/conf puts in every configuration: the dispatcher and the
	// inbound and outbound managers.
	_ "github.com/xtls/xray-core/app/dispatcher"
	_ "github.com/xtls/xray-core/app/proxyman/inbound"
	_ "github.com/xtls/xray-core/app/proxyman/outbound"

	// The configuration's log, policy, routing and stats.
	_ "github.com/xtls/xray-core/app/log"
	_ "github.com/xtls/xray-core/app/policy"
	_ "github.com/xtls/xray-core/app/router"
	_ "github.com/xtls/xray-core/app/stats"

	// The TUN inbound.
	_ "github.com/xtls/xray-core/proxy/tun"

	// The outbounds: the four protocols of the links and door entries,
	// the autoselect group, direct (freedom) and block (blackhole).
	_ "github.com/xtls/xray-core/proxy/autoselect"
	_ "github.com/xtls/xray-core/proxy/blackhole"
	_ "github.com/xtls/xray-core/proxy/freedom"
	_ "github.com/xtls/xray-core/proxy/shadowsocks"
	_ "github.com/xtls/xray-core/proxy/trojan"
	_ "github.com/xtls/xray-core/proxy/vless/outbound"
	_ "github.com/xtls/xray-core/proxy/vmess/outbound"
	// Sets tagged.Dialer, which the autoselect outbound dials its members
	// with.
	_ "github.com/xtls/xray-core/transport/internet/tagged/taggedimpl"

	// The transports, and the UDP dialer every UDP connection out of an
	// outbound goes through.
	_ "github.com/xtls/xray-core/transport/internet/grpc"
	_ "github.com/xtls/xray-core/transport/internet/httpupgrade"
	_ "github.com/xtls/xray-core/transport/internet/kcp"
	_ "github.com/xtls/xray-core/transport/internet/splithttp"
	_ "github.com/xtls/xray-core/transport/internet/tcp"
	_ "github.com/xtls/xray-core/transport/internet/udp"
	_ "github.com/xtls/xray-core/transport/internet/websocket"
	// The tcp transport's header: none, or an HTTP request.
	_ "github.com/xtls/xray-core/transport/internet/headers/http"
	_ "github.com/xtls/xray-core/transport/internet/headers/noop"

	// The security layers.
	_ "github.com/xtls/xray-core/transport/internet/reality"
	_ "github.com/xtls/xray-core/transport/internet/tls"

	// The final masks: the TLS hello fragment, and the mKCP framing of the
	// "mkcp-legacy" mask.
	_ "github.com/xtls/xray-core/transport/internet/finalmask/fragment"
	_ "github.com/xtls/xray-core/transport/internet/finalmask/mkcp/aes128gcm"
	_ "github.com/xtls/xray-core/transport/internet/finalmask/mkcp/header"
	_ "github.com/xtls/xray-core/transport/internet/finalmask/mkcp/original"
)
