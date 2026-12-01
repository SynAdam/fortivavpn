package link

import (
	"encoding/base64"
	"encoding/json"
	"net/netip"
	"testing"
)

// FuzzParse reads any text as a link and, when it is read, builds its
// outbound both ways and writes it as JSON. Nothing may panic: links come
// from the backend, from subscriptions and from what people paste.
func FuzzParse(f *testing.F) {
	for _, seed := range []string{
		"vless://" + testID + "@192.0.2.1:443?type=ws&security=tls&sni=cdn.example.net&fragment=tlshello,10-20,1-2#door",
		"vless://" + testID + "@[2001:db8::7]:443?type=tcp&security=reality&pbk=cHVibGljLWtleQ&sid=ab12",
		"vless://" + testID + "@door.example.net:443?type=xhttp&security=tls&extra=%7B%22xPaddingBytes%22%3A%221-2%22%7D",
		"vless://" + testID + "@192.0.2.1:443?type=grpc&serviceName=s&mode=multi&security=tls&fm=%7B%22tcp%22%3A%5B%5D%7D",
		"vless://" + testID + "@192.0.2.1:443?type=tcp&security=tls&fm=%7B%22tcp%22%3A%5B%7B%22type%22%3A%22fragment%22%2C%22settings%22%3A%7B%7D%7D%5D%7D+x",
		"vless://" + testID + "@192.0.2.1:443?type=tcp&headerType=http&host=a.example.net,b.example.net&path=/a,/b",
		"vmess://" + base64.StdEncoding.EncodeToString([]byte(`{"add":"192.0.2.20","port":443,"id":"`+testID+`","net":"grpc","path":"s","type":"multi","tls":"tls"}`)),
		"vmess://" + testID + "@192.0.2.24:443?type=ws&security=tls&encryption=auto",
		"trojan://made-up-password@192.0.2.31:443?type=ws&host=cdn.example.net#tr",
		"trojan://made-up-password@door.example.net:443",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass")) + "@192.0.2.40:8388/?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dexample.com#ss",
		"ss://" + base64.StdEncoding.EncodeToString([]byte("chacha20-ietf-poly1305:pass@[2001:db8::40]:8388")),
		"ss://2022-blake3-aes-128-gcm:a%2Bb%3D@192.0.2.41:8388?type=ws&security=tls",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-128-gcm:pass")) + "@192.0.2.42:8388/?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dexample.com%3Bpath%3D%2Fa%3Bobfs-uri%3D%2Fb",
		"vless://" + testID + "@192.0.2.1:443?type=ws&type=quic&security=tls&sni=a.example.net&amp;sni=b.example.net",
	} {
		f.Add(seed)
	}
	addr := netip.MustParseAddr("192.0.2.99")
	f.Fuzz(func(t *testing.T, raw string) {
		l, err := Parse(raw)
		if err != nil {
			return
		}
		_ = l.IsIP()
		for _, build := range []func() (any, error){
			func() (any, error) { return l.Outbound("proxy") },
			func() (any, error) { return l.OutboundAt("proxy", addr) },
		} {
			out, err := build()
			if err != nil {
				continue
			}
			if _, err := json.Marshal(out); err != nil {
				t.Fatalf("the outbound of a read link cannot be written: %v", err)
			}
		}
	})
}
