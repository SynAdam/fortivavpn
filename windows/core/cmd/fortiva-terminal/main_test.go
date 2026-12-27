package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/agent"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/localproxy"
)

func TestMain(m *testing.M) {
	assets, err := filepath.Abs("../../.assets")
	if err != nil {
		panic(err)
	}
	if _, err := os.Stat(filepath.Join(assets, "geosite.dat")); err != nil {
		fmt.Fprintln(os.Stderr, "run windows/core/stage.sh first: it stages the routing data these tests build against")
		os.Exit(1)
	}
	os.Setenv("XRAY_LOCATION_ASSET", assets)
	os.Exit(m.Run())
}

const testUUID = "11111111-2222-3333-4444-555555555555"

// siteHost is a name no routing list holds, so a request for it goes to the
// door, which sends it to the test site whatever the name. The agent's
// tests use it too. A name under .example would go around the tunnel, by
// the rule for private and reserved names.
const siteHost = "probe.fortiva-router-e2e.net"

// door starts a VLESS door on the loopback address that sends every
// connection to target, and returns its link.
func door(t *testing.T, target string) string {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := l.Addr().(*net.TCPAddr).Port
	l.Close()
	cfg := fmt.Sprintf(`{
	  "inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "vless",
	    "settings": {"clients": [{"id": %q}], "decryption": "none"}}],
	  "outbounds": [{"protocol": "freedom", "settings": {"redirect": %q,
	    "finalRules": [{"action": "allow"}]}}]
	}`, port, testUUID, target)
	var inst *core.Instance
	engine.Exclusive(func() { inst, err = core.StartInstance("json", []byte(cfg)) })
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = inst.Close() })
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#test", testUUID, port)
}

// The proxy port carries a program's request through the tunnel, and says
// "not connected" while no tunnel is up.
func TestTheProxyPortCarriesAProgramThroughTheTunnel(t *testing.T) {
	site := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/generate_204" {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		_, _ = io.WriteString(w, "reached "+r.Host+r.URL.Path)
	}))
	defer site.Close()
	port := site.Listener.Addr().(*net.TCPAddr).Port
	probe := "http://" + siteHost + ":" + strconv.Itoa(port) + "/generate_204"
	eng := engine.New(engine.Options{
		VerifyURLs: []string{probe}, PingURL: probe, VerifyTimeout: 5 * time.Second,
		Resolve: func(context.Context, string) ([]netip.Addr, error) { return nil, errors.New("no lookups here") },
	})
	defer eng.Close()

	proxy := &localproxy.Server{Dial: dialThrough(eng), User: localproxy.DefaultUser, Password: "test-password-of-this-run"}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() { _ = proxy.Serve(ctx, l) }()
	proxyURL := &url.URL{Scheme: "http", User: url.UserPassword(proxy.User, proxy.Password), Host: l.Addr().String()}
	client := &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)}}
	target := "http://" + siteHost + ":" + strconv.Itoa(port) + "/page"

	resp, err := client.Get(target)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("with no tunnel the port answered %d, want 503", resp.StatusCode)
	}

	st, err := eng.Connect(config.Request{Link: door(t, site.Listener.Addr().String())})
	if err != nil {
		t.Fatal(err)
	}
	for st.State == engine.Connecting {
		st = eng.Watch(ctx, st.Seq)
	}
	if st.State != engine.Connected {
		t.Fatalf("the tunnel did not come up: %+v", st)
	}
	resp, err = client.Get(target)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.HasPrefix(string(body), "reached "+siteHost) {
		t.Fatalf("answered %d: %s", resp.StatusCode, body)
	}
	if err := liveness(eng, probe)(ctx); err != nil {
		t.Fatalf("the tunnel's check failed: %v", err)
	}

	if _, err := eng.Dial(ctx, "udp", siteHost+":53"); err == nil {
		t.Fatal("a UDP dial was taken")
	}
}

func TestThePreviewCodeIsKeptForTheNextRun(t *testing.T) {
	dir := t.TempDir()
	t.Setenv(CodeEnv, "")
	if _, err := previewCode(dir, ""); !errors.Is(err, errNoCode) {
		t.Fatalf("no code: %v", err)
	}
	if code, err := previewCode(dir, " 0123456789abcdef "); err != nil || code != "0123456789abcdef" {
		t.Fatalf("given: %q %v", code, err)
	}
	info, err := os.Stat(filepath.Join(dir, codeName))
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("the kept code: %v %v", info, err)
	}
	if code, err := previewCode(dir, ""); err != nil || code != "0123456789abcdef" {
		t.Fatalf("kept: %q %v", code, err)
	}
	t.Setenv(CodeEnv, "fedcba9876543210")
	if code, _ := previewCode(dir, ""); code != "fedcba9876543210" {
		t.Fatalf("from the environment: %q", code)
	}
}

func TestTheStateDirectoryFollowsTheEnvironment(t *testing.T) {
	t.Setenv(DirEnv, "/tmp/h.example-state")
	if dir, _ := stateDir(); dir != "/tmp/h.example-state" {
		t.Fatalf("dir %q", dir)
	}
	t.Setenv(DirEnv, "")
	if dir, _ := stateDir(); filepath.Base(dir) != "fortiva-terminal" {
		t.Fatalf("dir %q", dir)
	}
}

func TestTheEnvLinesPointEveryKindOfToolAtThePort(t *testing.T) {
	out := envLines(proxyPort{Address: "127.0.0.1:10808", User: "fortiva", Password: "pw_of-the-run"})
	for _, want := range []string{
		"export http_proxy='http://fortiva:pw_of-the-run@127.0.0.1:10808'\n",
		"export HTTPS_PROXY='http://fortiva:pw_of-the-run@127.0.0.1:10808'\n",
		"export ALL_PROXY='socks5h://fortiva:pw_of-the-run@127.0.0.1:10808'\n",
		"export no_proxy='localhost,127.0.0.1,::1'\n",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("no %q in:\n%s", want, out)
		}
	}
}

// The status names the port, never its password; "proxy" gives both, to the
// user whose socket it is.
func TestOnlyTheProxyCallGivesThePassword(t *testing.T) {
	port := proxyPort{Address: "127.0.0.1:10808", User: "fortiva", Password: "pw-of-the-run"}
	raw, _ := json.Marshal(withPort(agent.Status{State: agent.StateConnected}, port))
	var st map[string]any
	_ = json.Unmarshal(raw, &st)
	if st["proxy"] != port.Address || st["state"] != "connected" || strings.Contains(string(raw), port.Password) {
		t.Fatalf("status %s", raw)
	}

	dir, err := os.MkdirTemp("", "ft")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	sock := filepath.Join(dir, socketName)
	if answers(sock) {
		t.Fatal("a socket nobody serves answered")
	}
	l, err := control.Listen(sock)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	srv := &control.Server{Handler: handler(engine.New(engine.Options{}), nil, engine.NewLogSink(nil, false), port)}
	go func() { _ = srv.Serve(ctx, l) }()
	if !answers(sock) {
		t.Fatal("a running program did not answer, so a second run would start")
	}
	t.Setenv(DirEnv, dir)
	var b strings.Builder
	if err := printEnv(&b); err != nil || !strings.Contains(b.String(), port.Password) {
		t.Fatalf("env: %q %v", b.String(), err)
	}
	info, err := os.Stat(sock)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("the socket: %v %v", info, err)
	}
}

func TestOnlyALoopbackPortIsTaken(t *testing.T) {
	if err := localproxy.Loopback(DefaultListen); err != nil {
		t.Fatal(err)
	}
}

// The line the banner gives works from any folder, with the program in a
// folder that is not on PATH and whose name needs quoting. When run was
// started with FORTIVA_TERMINAL_DIR, the line gives env the same folder,
// because a new terminal does not have the variable.
func TestTheBannersEnvLineWorksFromAnyFolder(t *testing.T) {
	if _, err := os.Stat("/bin/sh"); err != nil {
		t.Skip("no /bin/sh")
	}
	for _, tc := range []struct {
		name string
		dir  string
	}{
		{"the default folder", ""},
		{"a folder of " + DirEnv, filepath.Join(t.TempDir(), "my state's folder")},
	} {
		t.Run(tc.name, func(t *testing.T) {
			dir := filepath.Join(t.TempDir(), "it's unpacked here")
			if err := os.Mkdir(dir, 0o755); err != nil {
				t.Fatal(err)
			}
			// The stand-in program notes the folder env was given, as
			// the real one finds its socket by it.
			seen := filepath.Join(t.TempDir(), "seen")
			exe := filepath.Join(dir, "fortiva-terminal")
			fake := "#!/bin/sh\n[ \"$1\" = env ] || exit 1\n" +
				"printf %s \"$" + DirEnv + "\" > " + shellWord(seen) + "\n" +
				"echo \"export FORTIVA_SEEN='yes'\"\n"
			if err := os.WriteFile(exe, []byte(fake), 0o755); err != nil {
				t.Fatal(err)
			}
			text := banner("127.0.0.1:10808", exe, tc.dir)
			var line string
			for _, l := range strings.Split(text, "\n") {
				if l = strings.TrimSpace(l); strings.HasPrefix(l, "eval ") {
					line = l
				}
			}
			if line == "" {
				t.Fatalf("no eval line in the banner:\n%s", text)
			}
			// A new terminal: another folder, and neither the program's
			// folder on PATH nor the variable set.
			cmd := exec.Command("/bin/sh", "-c", line+` && printf %s "$FORTIVA_SEEN"`)
			cmd.Dir = t.TempDir()
			cmd.Env = []string{"PATH=/usr/bin:/bin"}
			out, err := cmd.CombinedOutput()
			if err != nil || string(out) != "yes" {
				t.Fatalf("%s gave %q (%v)", line, out, err)
			}
			got, err := os.ReadFile(seen)
			if err != nil {
				t.Fatal(err)
			}
			if string(got) != tc.dir {
				t.Fatalf("%s gave env the folder %q, want %q", line, got, tc.dir)
			}
		})
	}
}

// run shows the Terms line and the privacy policy before it registers, as
// the apps do on their first run and the router's install.sh does.
func TestTheBannerNamesTheTermsAndThePrivacyPolicy(t *testing.T) {
	text := banner("127.0.0.1:10808", "/opt/fortiva-terminal/fortiva-terminal", "")
	for _, want := range []string{
		"By continuing you agree to the Terms: https://fortivavpn.com/terms\n",
		"https://fortivavpn.com/privacy\n",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("the banner lacks %q:\n%s", want, text)
		}
	}
}

// The control call "redeem" ("fortiva-terminal redeem CODE") shows a creator's
// code's terms first, and applies it only with --yes.
func TestTheRedeemCallShowsACreatorsCodeFirst(t *testing.T) {
	var asked []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		_, after, _ := strings.Cut(r.URL.Path, "/codes")
		switch {
		case strings.HasSuffix(after, "/preview"):
			asked = append(asked, "preview")
			_, _ = io.WriteString(w, `{"code":"SARA","can_use":true}`)
		case after == "/redeem":
			asked = append(asked, "apply "+string(body))
			_, _ = io.WriteString(w, `{"code":"SARA","mode":"on"}`)
		}
	}))
	defer srv.Close()
	store, err := agent.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ag := agent.New(agent.Options{Store: store, API: &agent.API{Base: srv.URL, Platform: "terminal"}, Tunnel: engine.New(engine.Options{})})
	h := handler(nil, ag, nil, proxyPort{})
	redeem := func(typed ...string) string {
		t.Helper()
		params, err := agent.CodeParams(typed)
		if err != nil {
			t.Fatal(err)
		}
		out, err := h(context.Background(), "redeem", json.RawMessage(params))
		if err != nil {
			t.Fatalf("redeem: %v", err)
		}
		data, _ := json.Marshal(out)
		return string(data)
	}
	if got := redeem("SARA"); !strings.HasPrefix(got, `{"confirm":"Not applied yet.`) || !strings.Contains(got, `"preview":{"can_use":true,"code":"SARA"}`) {
		t.Fatalf("the terms: %s", got)
	}
	if got := redeem("SARA", "--yes"); got != `{"creator":true,"ok":true,"result":{"code":"SARA","mode":"on"}}` {
		t.Fatalf("applied: %s", got)
	}
	if got := strings.Join(asked, ", "); got != `preview, apply {"code":"SARA","source":"typed"}` {
		t.Fatalf("the backend was asked %s", got)
	}
	if _, err := h(context.Background(), "redeem", json.RawMessage(`{"yes":true}`)); err == nil || !strings.Contains(err.Error(), control.CodeBadRequest) {
		t.Fatalf("no code: %v, want a bad request", err)
	}
}

// The control call "gift" ("fortiva-terminal gift") takes the gift of the
// event in the last answer and says so in JSON, or says why not, as the
// router's does.
func TestTheGiftCall(t *testing.T) {
	const door = `{"server_id":1,"inbound_id":1,"door":"tcp-reality","uri":"vless://made-up-id@192.0.2.1:443?type=tcp#Fortiva%20DE%20Nuremberg"}`
	var claims []string
	refuse := ""
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if strings.HasSuffix(r.URL.Path, "/event-gift/claim") {
			claims = append(claims, string(body))
			if refuse != "" {
				http.Error(w, `{"detail":{"reason":"`+refuse+`"}}`, http.StatusUnprocessableEntity)
				return
			}
			_, _ = io.WriteString(w, `{"claimed":true,"event_id":7,"until":"2027-01-20T20:30:00Z","quota":{"unlimited":false}}`)
			return
		}
		_, _ = io.WriteString(w, `{"paths":[`+door+`],"quota":{"unlimited":false,"limit_bytes":4,"remaining_bytes":4},"gift_event":{"id":7,"picture":"tree","ends_at":"2099-01-20T20:30:00Z","bytes_per_day":5,"claimed":false}}`)
	}))
	defer srv.Close()
	store, err := agent.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ag := agent.New(agent.Options{Store: store, API: &agent.API{Base: srv.URL, Platform: "terminal"}, Tunnel: engine.New(engine.Options{})})
	h := handler(nil, ag, nil, proxyPort{})
	gift := func() string {
		t.Helper()
		out, err := h(context.Background(), "gift", nil)
		if err != nil {
			t.Fatalf("gift: %v", err)
		}
		data, _ := json.Marshal(out)
		return string(data)
	}
	if got := gift(); got != `{"error":"no_gift"}` {
		t.Fatalf("before the first answer: %s", got)
	}
	// Choosing a location fetches the doors, and the answer has the gift.
	if _, err := h(context.Background(), "location", json.RawMessage(`{"server_id":9}`)); err != nil {
		t.Fatal(err)
	}
	if got := gift(); got != `{"ok":true,"until":"2027-01-20T20:30:00Z"}` {
		t.Fatalf("the gift taken: %s", got)
	}
	if len(claims) != 1 || claims[0] != `{"event_id":7}` {
		t.Fatalf("the backend got the claims %q", claims)
	}
	refuse = "not_eligible"
	if got := gift(); got != `{"error":"not_eligible"}` {
		t.Fatalf("refused: %s", got)
	}
	if got := gift(); got != `{"error":"no_gift"}` {
		t.Fatalf("after a refusal: %s", got)
	}
}
