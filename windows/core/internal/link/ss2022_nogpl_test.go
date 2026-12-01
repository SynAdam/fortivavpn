//go:build fortiva_nogpl

package link

import (
	"strings"
	"testing"
)

// The iOS build has no Shadowsocks 2022 (ss2022.go).
func TestShadowsocks2022IsNotInThisBuild(t *testing.T) {
	for _, m := range []string{"2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305"} {
		l, err := Parse("ss://" + m + ":MDEyMzQ1Njc4OWFiY2RlZg%3D%3D@192.0.2.42:8388")
		if err == nil {
			_, err = l.Outbound("proxy")
		}
		if err == nil || !strings.Contains(err.Error(), "cipher") {
			t.Errorf("%s: %v, want it refused", m, err)
		}
	}
}
