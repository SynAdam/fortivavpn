//go:build !fortiva_nogpl

package link

import (
	"reflect"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

func TestShadowsocks2022(t *testing.T) {
	out := mustOutbound(t, "ss://2022-blake3-aes-128-gcm:MDEyMzQ1Njc4OWFiY2RlZg%3D%3D@192.0.2.42:8388")
	want := xray.ShadowsocksSettings{Servers: []xray.ShadowsocksServer{{
		Address: "192.0.2.42", Port: 8388, Method: "2022-blake3-aes-128-gcm", Password: "MDEyMzQ1Njc4OWFiY2RlZg==", Level: 8,
	}}}
	if out.Protocol != "shadowsocks" || !reflect.DeepEqual(out.Settings, want) {
		t.Fatalf("%s %+v", out.Protocol, out.Settings)
	}
}
