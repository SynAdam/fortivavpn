//go:build !fortiva_nogpl

package link

// The Shadowsocks 2022 methods. Until v26.9.30 Xray-core implemented them
// with sing and sing-shadowsocks, which are GPL-3.0, and since then with its
// own code (MPL-2.0). The iOS build (the fortiva_nogpl tag, with
// ios/core/patches) still leaves that code out, so there its core does not
// have these methods and a link that names one is refused like any other
// cipher the core lacks.
func init() {
	for _, m := range []string{"2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305"} {
		ssMethods[m] = true
	}
}
