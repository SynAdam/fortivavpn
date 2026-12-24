package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
)

// Test inputs are made up: documentation addresses, example names and a
// made-up id. The doors that are dialled listen on this machine's loopback
// address, the only one a test can listen on.
const testUUID = "11111111-2222-3333-4444-555555555555"

// backendOutbound is a door outbound as the backend writes one: VLESS over
// ws and TLS through a TLS hello splitter.
const backendOutbound = `{
  "outbound": {
    "tag": "proxy", "protocol": "vless",
    "settings": {"vnext": [{"address": "203.0.113.7", "port": 443,
      "users": [{"id": "` + testUUID + `", "level": 8, "encryption": "none"}]}]},
    "streamSettings": {
      "network": "ws", "security": "tls",
      "wsSettings": {"path": "/made-up-path", "headers": {"Host": "cdn.example.net"}},
      "tlsSettings": {"serverName": "cdn.example.net", "fingerprint": "chrome"},
      "sockopt": {"dialerProxy": "fragment"}
    }
  },
  "helper_outbounds": [{
    "tag": "fragment", "protocol": "freedom",
    "settings": {"fragment": {"packets": "tlshello", "length": "100-200", "interval": "10-20"}}
  }]
}`

func TestScrub(t *testing.T) {
	secrets := []string{"door.example.net", testUUID, "made-up-password", "cdn.example.com", "made-up"}
	for _, c := range []struct{ in, want string }{
		{"dial tcp 192.0.2.7:443: connect: connection refused", "dial tcp <address>:443: connect: connection refused"},
		{"dial tcp [2001:db8::7]:443: i/o timeout", "dial tcp <address>:443: i/o timeout"},
		// An IPv4-mapped address, as Go prints one, goes whole.
		{"dial tcp [::ffff:192.0.2.1]:443: connect: connection refused", "dial tcp <address>:443: connect: connection refused"},
		{"read udp ::ffff:198.51.100.9:53: timeout", "read udp <address>:53: timeout"},
		{"dial tcp [2001:db8::192.0.2.33]:443: i/o timeout", "dial tcp <address>:443: i/o timeout"},
		{"lookup door.example.net: no such host", "lookup <link value>: no such host"},
		{"tls: handshake for other.example.org failed", "tls: handshake for <name> failed"},
		{"user " + testUUID + " refused", "user <link value> refused"},
		{"bad id 99999999-aaaa-bbbb-cccc-dddddddddddd", "bad id <id>"},
		// The longer value goes whole, although a shorter one is inside it.
		{"trojan made-up-password wrong", "trojan <link value> wrong"},
		{"verify: no answer in 3000 ms", "verify: no answer in 3000 ms"},
		{"proxy/vless/outbound: failed to find an available destination > EOF", "proxy/vless/outbound: failed to find an available destination > EOF"},
	} {
		if got := scrub(c.in, secrets); got != c.want {
			t.Errorf("%q: got %q, want %q", c.in, got, c.want)
		}
	}
}

func TestOutboundValuesAreScrubbed(t *testing.T) {
	values := outboundValues(backendOutbound)
	for _, want := range []string{"203.0.113.7", testUUID, "cdn.example.net", "/made-up-path"} {
		if !contains(values, want) {
			t.Errorf("the outbound's %q is not among the values scrubbed", want)
		}
	}
	// Setting words stay readable in an error.
	for _, word := range []string{"vless", "tls", "ws", "fragment", "tlshello", "chrome"} {
		if contains(values, word) {
			t.Errorf("the setting word %q is scrubbed", word)
		}
	}
	got := scrub("transport/internet/websocket: failed to dial to cdn.example.net/made-up-path > tls: bad", values)
	if strings.Contains(got, "made-up-path") || strings.Contains(got, "cdn.example.net") {
		t.Fatalf("an outbound value is left: %q", got)
	}
}

func contains(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

func TestClassify(t *testing.T) {
	for _, c := range []struct{ reason, text, want string }{
		{"", "link could not be read", classLink},
		{engine.ReasonConfig, "invalid link: the h2 transport, which Xray-core removed", classLink},
		{engine.ReasonConfig, "door 0: lookup door.example.net: no such host", classDNS},
		{engine.ReasonConfig, "no usable door", classConfig},
		{engine.ReasonStart, "core: failed to build outbound: something", classStart},
		{engine.ReasonVerify, `Get "http://probe.example.net/": proxy/vless/outbound: failed to find an available destination > dial tcp 192.0.2.7:443: connect: connection refused`, classRefused},
		{engine.ReasonVerify, "read tcp 192.0.2.7:443: connection reset by peer", classReset},
		{engine.ReasonVerify, "dial tcp 192.0.2.7:443: connect: network is unreachable", classUnreachable},
		{engine.ReasonVerify, "dial tcp [2001:db8::7]:443: connect: no route to host", classUnreachable},
		{engine.ReasonVerify, "dial tcp: lookup door.example.net on 192.0.2.53:53: i/o timeout", classDNS},
		{engine.ReasonVerify, "tls: failed to verify certificate: x509: certificate is valid for a.example.net", classTLS},
		{engine.ReasonVerify, "REALITY: processed invalid connection", classTLS},
		{engine.ReasonVerify, `Get "https://www.example.com/generate_204": net/http: TLS handshake timeout`, classTimeout},
		{engine.ReasonVerify, "context deadline exceeded (Client.Timeout exceeded while awaiting headers)", classTimeout},
		{"", "no answer in 3000 ms", classTimeout},
		{engine.ReasonVerify, `Get "http://probe.example.net/": EOF`, classEOF},
		{engine.ReasonVerify, "probe answered HTTP 403", classHTTP},
		{engine.ReasonVerify, "something new", classOther},
	} {
		if got := classify(c.reason, c.text); got != c.want {
			t.Errorf("%s %q: got %s, want %s", c.reason, c.text, got, c.want)
		}
	}
}

func TestDescribe(t *testing.T) {
	vless := "vless://" + testUUID + "@192.0.2.10:443?encryption=none&security=tls&sni=door.example.net&type=ws&path=%2Fws"
	for _, c := range []struct {
		name, link, outbound string
		want                 result
	}{
		{"tls over ws", vless, "",
			result{Scheme: "vless", Transport: "ws", Security: "tls"}},
		{"split by the link", vless + "&fragment=tlshello,10-20,1-2", "",
			result{Scheme: "vless", Transport: "ws", Security: "tls", Split: true}},
		{"REALITY is never split",
			"vless://" + testUUID + "@192.0.2.10:443?encryption=none&security=reality&sni=door.example.net&pbk=cHVibGljLWtleQ&type=tcp&fragment=tlshello,10-20,1-2", "",
			result{Scheme: "vless", Transport: "tcp", Security: "reality"}},
		{"a door with a name", "trojan://made-up-password@door.example.net:443?security=tls&type=grpc&serviceName=made-up", "",
			result{Scheme: "trojan", Transport: "grpc", Security: "tls"}},
		{"the backend's outbound, split by its helper", "vless://" + testUUID + "@192.0.2.10:443?encryption=none&type=tcp", backendOutbound,
			result{Scheme: "vless", Transport: "ws", Security: "tls", Split: true, DoorOutbound: outboundUsed}},
		{"an outbound the app refuses", "vless://" + testUUID + "@192.0.2.10:443?encryption=none&type=tcp",
			strings.Replace(backendOutbound, `"fingerprint": "chrome"`, `"fingerprint": "chrome", "keyLogFile": "/tmp/k"`, 1),
			result{Scheme: "vless", Transport: "tcp", Security: "none", DoorOutbound: outboundUnused}},
		{"a link the app cannot read", "vless://not-a-door", "", result{}},
	} {
		t.Run(c.name, func(t *testing.T) {
			req := config.Request{Link: c.link}
			if c.outbound != "" {
				req.DoorOutbounds = []string{c.outbound}
			}
			var got result
			got.describe(req, nil)
			if got != c.want {
				t.Fatalf("got %+v, want %+v", got, c.want)
			}
		})
	}

	// A second describe, as sweep runs when the core refused the backend's
	// outbound, keeps nothing of the first: here the link alone cannot be
	// built, so only the link's own fields are left.
	var r result
	r.describe(config.Request{Link: "vless://" + testUUID + "@192.0.2.10:443?encryption=none&type=tcp",
		DoorOutbounds: []string{backendOutbound}}, nil)
	if !r.Split || r.DoorOutbound != outboundUsed {
		t.Fatalf("the first describe: %+v", r)
	}
	h2 := "vless://" + testUUID + "@192.0.2.10:443?encryption=none&security=tls&sni=door.example.net&type=h2"
	l, err := link.Parse(h2)
	if err != nil {
		t.Fatal(err)
	}
	r.describe(config.Request{Link: h2}, l)
	if want := (result{Scheme: "vless", Transport: "h2", Security: "tls"}); r != want {
		t.Fatalf("the second describe: got %+v, want %+v", r, want)
	}
}

func TestPrivateFileFollowsSymlinks(t *testing.T) {
	dir := t.TempDir()
	repo := filepath.Join(dir, "repo")
	if err := os.MkdirAll(filepath.Join(repo, ".git"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(repo, "sub"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "sub", "links.txt"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	// A folder outside the repository that is a symlink into it.
	outside := filepath.Join(dir, "outside")
	if err := os.Symlink(filepath.Join(repo, "sub"), outside); err != nil {
		t.Fatal(err)
	}
	if err := privateFile(filepath.Join(outside, "links.txt")); err == nil || !strings.Contains(err.Error(), "git repository") {
		t.Errorf("a file in a repository reached through a symlinked folder: %v", err)
	}
	// A file that is a symlink into the repository.
	if err := os.Symlink(filepath.Join(repo, "sub", "links.txt"), filepath.Join(dir, "links.txt")); err != nil {
		t.Fatal(err)
	}
	if err := privateFile(filepath.Join(dir, "links.txt")); err == nil || !strings.Contains(err.Error(), "git repository") {
		t.Errorf("a symlink to a file in a repository: %v", err)
	}
}

func TestPrivateFile(t *testing.T) {
	dir := t.TempDir()
	open := filepath.Join(dir, "open.txt")
	if err := os.WriteFile(open, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := privateFile(open); err == nil || !strings.Contains(err.Error(), "chmod 600") {
		t.Errorf("a file others can read: %v", err)
	}
	private := filepath.Join(dir, "private.txt")
	if err := os.WriteFile(private, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := privateFile(private); err != nil {
		t.Errorf("a private file outside any repository: %v", err)
	}
	repo := filepath.Join(dir, "repo")
	if err := os.MkdirAll(filepath.Join(repo, ".git", "x"), 0o700); err != nil {
		t.Fatal(err)
	}
	inRepo := filepath.Join(repo, "sub", "links.txt")
	if err := os.MkdirAll(filepath.Dir(inRepo), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(inRepo, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := privateFile(inRepo); err == nil || !strings.Contains(err.Error(), "git repository") {
		t.Errorf("a file inside a repository: %v", err)
	}
}

// writeDoors writes lines to a private file and returns its path.
func writeDoors(t *testing.T, lines ...string) string {
	t.Helper()
	file := filepath.Join(t.TempDir(), "doors.txt")
	if err := os.WriteFile(file, []byte(strings.Join(lines, "\n")+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	return file
}

func TestReadDoorsKeepsLineNumbers(t *testing.T) {
	asText, _ := json.Marshal(map[string]any{"link": "vless://a", "doorOutbound": `{"outbound": {}}`})
	file := writeDoors(t,
		"# doors",
		"",
		"vless://a",
		`{"label": "one", "link": "vless://b", "doorOutbound": {"outbound": {}}}`,
		string(asText),
		`{"link": "vless://c", "secret": "secret-words"}`,
		`{"link": "vless://d"} {"link": "vless://e"}`,
	)
	doors, err := readDoors(file)
	if err != nil {
		t.Fatal(err)
	}
	var lines []int
	for _, d := range doors {
		lines = append(lines, d.line)
	}
	if !reflect.DeepEqual(lines, []int{3, 4, 5, 6, 7}) {
		t.Fatalf("line numbers %v", lines)
	}
	if doors[1].Label != "one" || outboundText(doors[1].DoorOutbound) != `{"outbound": {}}` {
		t.Errorf("an outbound written as an object: %+v", doors[1])
	}
	if outboundText(doors[2].DoorOutbound) != `{"outbound": {}}` {
		t.Errorf("an outbound written as text: %q", doors[2].DoorOutbound)
	}
	for _, d := range doors[3:] {
		if !d.unreadable || d.Link != "" {
			t.Errorf("line %d should be unreadable and empty: %+v", d.line, d)
		}
	}
	if _, err := readDoors(writeDoors(t, "# only a comment")); err == nil {
		t.Error("a file with no door: want an error")
	}
}

// Doors run at once still come out in the file's order, and no more of
// them run at once than asked.
func TestEachKeepsTheFileOrder(t *testing.T) {
	doors := make([]door, 9)
	for i := range doors {
		doors[i].line = i + 1
	}
	var running, most atomic.Int32
	var mu sync.Mutex
	var got []int
	each(doors, 3, func(d door) result {
		now := running.Add(1)
		for {
			m := most.Load()
			if now <= m || most.CompareAndSwap(m, now) {
				break
			}
		}
		// The first doors take the longest.
		time.Sleep(time.Duration(len(doors)-d.line+1) * 10 * time.Millisecond)
		running.Add(-1)
		return result{Index: d.line}
	}, func(r result) {
		mu.Lock()
		got = append(got, r.Index)
		mu.Unlock()
	})
	if !reflect.DeepEqual(got, []int{1, 2, 3, 4, 5, 6, 7, 8, 9}) {
		t.Fatalf("order %v", got)
	}
	// Nine doors that take tens of milliseconds each fill every worker. A
	// sweep that ran one door at a time would keep the order trivially.
	if most.Load() != 3 {
		t.Fatalf("%d doors ran at once, want 3", most.Load())
	}
}

// web answers the test URL path /test-204 with 204 and anything else with
// 404. Every door below sends what it carries to it, so the URL's name is
// never looked up.
func web(t *testing.T) (base, addr string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/test-204" {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		http.NotFound(w, r)
	}))
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://probe.example.net:" + strconv.Itoa(port), srv.Listener.Addr().String()
}

func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

// testDoor is a VLESS server in this process that sends everything it
// carries to target. It returns its link and port.
func testDoor(t *testing.T, target string) (string, int) {
	t.Helper()
	port := freePort(t)
	cfg := fmt.Sprintf(`{
		"log": {"loglevel": "none"},
		"inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "vless",
			"settings": {"clients": [{"id": %q}], "decryption": "none"}}],
		"outbounds": [{"protocol": "freedom", "settings": {"redirect": %q,
			"finalRules": [{"action": "allow"}]}}]
	}`, port, testUUID, target)
	inst, err := core.StartInstance("json", []byte(cfg))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { inst.Close() })
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#door", testUUID, port), port
}

// silentDoor accepts connections and never answers. first gets the time it
// took its first connection.
func silentDoor(t *testing.T) (link string, first <-chan time.Time) {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	came := make(chan time.Time, 1)
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			select {
			case came <- time.Now():
			default:
			}
			t.Cleanup(func() { c.Close() })
		}
	}()
	return fmt.Sprintf("vless://%s@%s?type=tcp&security=none&encryption=none", testUUID, l.Addr()), came
}

// outboundTo is the backend's outbound for a VLESS door on this machine's
// port, with network as its transport.
func outboundTo(t *testing.T, port int, network string) json.RawMessage {
	t.Helper()
	raw, err := json.Marshal(map[string]any{"outbound": map[string]any{
		"tag": "proxy", "protocol": "vless",
		"settings": map[string]any{"vnext": []any{map[string]any{
			"address": "127.0.0.1", "port": port,
			"users": []any{map[string]any{"id": testUUID, "encryption": "none", "level": 8}},
		}}},
		"streamSettings": map[string]any{"network": network, "security": "none"},
	}})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func line(t *testing.T, fields map[string]any) string {
	t.Helper()
	raw, err := json.Marshal(fields)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// The limits of a run whose doors answer. Its doors are Xray instances in
// this process, and under -race on a busy computer a fetch through one has
// taken more than a second, and a door check more than the app's 3
// seconds. These leave room for that, and a door that stops answering
// still fails the test once they run out: on the start path at liveTimeout
// for each fetch, and in the door check at liveCheckWait, the most a check
// may wait.
const (
	liveTimeout   = 20 * time.Second
	liveCheckWait = 20 * time.Second
)

// liveOptions are the options of a run whose doors answer, or fail at once.
func liveOptions(t *testing.T) options {
	t.Helper()
	return options{assets: testAssets(t), timeout: liveTimeout, checkWait: liveCheckWait, parallel: 1}
}

// testAssets is the routing data stage.sh puts in windows/core/.assets.
func testAssets(t *testing.T) string {
	t.Helper()
	assets, err := filepath.Abs("../../.assets")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(assets, "geosite.dat")); err != nil {
		t.Skip("run windows/core/stage.sh first: it stages the routing data")
	}
	return assets
}

// sweepFile runs doorsweep on file and returns its output and its results.
func sweepFile(t *testing.T, file string, o options) (string, []result) {
	t.Helper()
	var out bytes.Buffer
	if err := run(file, o, &out); err != nil {
		t.Fatal(err)
	}
	if o.table {
		return out.String(), nil
	}
	var results []result
	for _, l := range strings.Split(strings.TrimSpace(out.String()), "\n") {
		var r result
		if err := json.Unmarshal([]byte(l), &r); err != nil {
			t.Fatalf("%v: %s", err, l)
		}
		results = append(results, r)
	}
	return out.String(), results
}

// neverNamed fails when out names a link, an address, an id or a host.
func neverNamed(t *testing.T, out string) {
	t.Helper()
	for _, never := range []string{"127.0.0.1", testUUID, "vless://", "probe.example.net", "door.example.net", "secret-words"} {
		if strings.Contains(out, never) {
			t.Errorf("the report names %q:\n%s", never, out)
		}
	}
}

func TestSweep(t *testing.T) {
	o := liveOptions(t)
	base, addr := web(t)
	o.url = base + "/test-204"
	live, livePort := testDoor(t, addr)
	closed := freePort(t)
	dead := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=ws&security=none&encryption=none#gone", testUUID, closed)
	deadTCP := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none", testUUID, closed)

	file := writeDoors(t,
		"# doors for the test",
		line(t, map[string]any{"label": "live door at door.example.net", "link": live}),
		dead,
		"{not a door: secret-words",
		// The link leads nowhere; only the backend's outbound reaches the
		// door, on the start path and in the door check alike.
		line(t, map[string]any{"link": deadTCP, "doorOutbound": outboundTo(t, livePort, "tcp")}),
		// The core refuses the h2 transport, so the start goes on from
		// the link.
		line(t, map[string]any{"link": live, "doorOutbound": outboundTo(t, livePort, "h2")}),
		"not a door at all: secret-words",
	)

	type want struct {
		ok                  bool
		err, start, check   string
		transport, outbound string
	}
	wants := map[int]want{
		2: {ok: true, transport: "tcp"},
		3: {err: classRefused, start: classRefused, check: classRefused, transport: "ws"},
		4: {err: classLink, start: classLink, check: classLink},
		5: {ok: true, transport: "tcp", outbound: outboundUsed},
		6: {ok: true, transport: "tcp", outbound: outboundRefused},
		7: {err: classLink, start: classLink, check: classLink},
	}
	check := func(results []result) {
		t.Helper()
		if len(results) != len(wants) {
			t.Fatalf("%d results, want %d", len(results), len(wants))
		}
		for i, r := range results {
			if r.Index != i+2 {
				t.Fatalf("result %d is line %d, want line %d", i, r.Index, i+2)
			}
			w := wants[r.Index]
			got := want{ok: r.OK, err: r.Error, start: r.Start.Error, check: r.Check.Error, transport: r.Transport, outbound: r.DoorOutbound}
			if got != w {
				t.Errorf("line %d: got %+v, want %+v (start %+v, check %+v)", r.Index, got, w, r.Start, r.Check)
			}
			if r.Core != coreName || r.Split {
				t.Errorf("line %d: core %q split %v", r.Index, r.Core, r.Split)
			}
		}
	}

	out, results := sweepFile(t, file, o)
	t.Log("\n" + out)
	neverNamed(t, out)
	check(results)
	first := results[0]
	if first.Label != "live door at <name>" || first.Scheme != "vless" || first.Security != "none" || first.Ms != first.Start.Ms {
		t.Errorf("the live door: %+v", first)
	}
	if dead := results[1]; dead.Check.TCP != "refused" {
		t.Errorf("the dead door's plain TCP connection: %q, want refused", dead.Check.TCP)
	}
	if t.Failed() {
		return
	}

	// Run at once, the doors come out the same and in the same order,
	// although they finish in another.
	o.parallel = 4
	out, results = sweepFile(t, file, o)
	neverNamed(t, out)
	check(results)
}

// silentUDP reads datagrams on a port of this machine and never answers.
// Nothing takes TCP on that port, so a plain TCP connection to it is
// refused.
func silentUDP(t *testing.T) int {
	t.Helper()
	c, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	go func() {
		buf := make([]byte, 2048)
		for {
			if _, _, err := c.ReadFrom(buf); err != nil {
				return
			}
		}
	}()
	return c.LocalAddr().(*net.UDPAddr).Port
}

// A door over mKCP runs on UDP, so its port refusing a plain TCP
// connection says nothing of it. The classes stay the core's own words (a
// door that never answers timed out), and the plain connection is still
// reported beside the check.
func TestSweepKCPKeepsTheCoresClass(t *testing.T) {
	o := options{assets: testAssets(t), timeout: 500 * time.Millisecond, parallel: 1}
	base, _ := web(t)
	o.url = base + "/test-204"
	kcp := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=kcp&security=none&encryption=none", testUUID, silentUDP(t))

	out, results := sweepFile(t, writeDoors(t, kcp), o)
	neverNamed(t, out)
	r := results[0]
	if r.Transport != "kcp" {
		t.Fatalf("transport %q, want kcp", r.Transport)
	}
	if r.Check.TCP != classRefused {
		t.Errorf("the plain TCP connection: %q, want refused", r.Check.TCP)
	}
	if r.Error != classTimeout || r.Start.Error != classTimeout || r.Check.Error != classTimeout {
		t.Errorf("classes: door %q, start %q, check %q; want timeout for each (start %+v, check %+v)",
			r.Error, r.Start.Error, r.Check.Error, r.Start, r.Check)
	}
}

// A door that takes the connection and never answers fails both paths as a
// timeout, at this run's limits: -timeout for the start's fetch, and the
// app's 3 seconds for the door check.
func TestSweepASilentDoor(t *testing.T) {
	o := options{assets: testAssets(t), timeout: 500 * time.Millisecond, parallel: 1}
	base, _ := web(t)
	o.url = base + "/test-204"
	silent, first := silentDoor(t)
	swept := time.Now()
	out, results := sweepFile(t, writeDoors(t, silent), o)
	neverNamed(t, out)
	r := results[0]
	if r.OK || r.Error != classTimeout || r.Start.Error != classTimeout || r.Check.Error != classTimeout || r.Transport != "tcp" {
		t.Fatalf("got %+v, start %+v, check %+v; want a timeout on both paths", r, r.Start, r.Check)
	}
	if r.Start.Reason != engine.ReasonVerify || r.Start.Ms < o.timeout.Milliseconds() {
		t.Fatalf("the start failed at %s after %d ms; want the fetch through the door, after at least %v", r.Start.Reason, r.Start.Ms, o.timeout)
	}
	// The start's time also counts the start of the door's core, which
	// takes seconds on a busy computer. The door takes its first
	// connection when the start's fetch dials it, after the core has
	// started, so the part of the start after that connection is the
	// fetch. The run began at swept, a little before the start did, so
	// fetch is never more than that part.
	var dialled time.Time
	select {
	case dialled = <-first:
	case <-time.After(10 * time.Second):
		t.Fatal("the door never took a connection")
	}
	fetch := swept.Add(time.Duration(r.Start.Ms) * time.Millisecond).Sub(dialled)
	t.Logf("the start took %d ms, %v of it after the door took the connection", r.Start.Ms, fetch.Round(time.Millisecond))
	if fetch > o.timeout+silentFetchSlack {
		t.Errorf("-timeout %v: the start went on %v after the door took the connection; want at most %v", o.timeout, fetch.Round(time.Millisecond), o.timeout+silentFetchSlack)
	}
	if !strings.Contains(r.Check.Detail, "no answer in 3000 ms") || r.Check.Ms < 3000 {
		t.Errorf("the check failed after %d ms: %q; want the app's 3 seconds", r.Check.Ms, r.Check.Detail)
	}
}

// silentFetchSlack is how much longer than -timeout TestSweepASilentDoor
// lets the start go on after the door took the connection: room for the
// engine to stop the door's core and report the failure.
const silentFetchSlack = 2 * time.Second

func TestSweepTable(t *testing.T) {
	o := liveOptions(t)
	o.table = true
	base, addr := web(t)
	o.url = base + "/test-204"
	live, _ := testDoor(t, addr)
	dead := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=ws&security=none&encryption=none#gone", testUUID, freePort(t))
	file := writeDoors(t, line(t, map[string]any{"label": "the live door", "link": live}), dead, "not a door: secret-words")

	out, _ := sweepFile(t, file, o)
	t.Log("\n" + out)
	neverNamed(t, out)
	for _, want := range []string{"core: ", "the live door", "pass", "refused", "line 2, start: refused", "plain TCP: refused", "line 3, check: link", "3 doors, 2 failed"} {
		if !strings.Contains(out, want) {
			t.Errorf("the table lacks %q", want)
		}
	}
}

// A test URL that answers with something other than 204 or 200 fails both
// paths with class http.
func TestSweepAWrongAnswer(t *testing.T) {
	o := liveOptions(t)
	base, addr := web(t)
	o.url = base + "/missing"
	live, _ := testDoor(t, addr)
	_, results := sweepFile(t, writeDoors(t, live), o)
	if r := results[0]; r.OK || r.Start.Error != classHTTP || r.Check.Error != classHTTP {
		t.Fatalf("got %+v, start %+v, check %+v", r, r.Start, r.Check)
	}
}

// With a NAT64 prefix a door on this machine is still reached: only public
// IPv4 addresses go to the prefix. The prefix is gone after the run.
func TestSweepWithNAT64(t *testing.T) {
	o := liveOptions(t)
	o.nat64 = "64:ff9b::/96"
	base, addr := web(t)
	o.url = base + "/test-204"
	live, _ := testDoor(t, addr)
	_, results := sweepFile(t, writeDoors(t, live), o)
	if r := results[0]; !r.OK {
		t.Fatalf("got %+v, start %+v, check %+v", r, r.Start, r.Check)
	}
	if engine.NAT64Prefix().IsValid() {
		t.Fatal("the run left the NAT64 prefix set")
	}
	if engine.NAT64Prefix() != (netip.Prefix{}) {
		t.Fatal("the prefix is not the zero prefix")
	}
}

func TestRunRefusesBadOptions(t *testing.T) {
	file := writeDoors(t, "vless://a")
	good := options{assets: testAssets(t), timeout: time.Second, parallel: 1}
	for name, change := range map[string]func(*options){
		"-parallel 0":     func(o *options) { o.parallel = 0 },
		"-parallel 33":    func(o *options) { o.parallel = 33 },
		"-timeout 0":      func(o *options) { o.timeout = 0 },
		"-url ftp":        func(o *options) { o.url = "ftp://www.example.com/" },
		"-url no host":    func(o *options) { o.url = "http:///generate_204" },
		"-nat64 IPv4":     func(o *options) { o.nat64 = "192.0.2.0/24" },
		"-nat64 /95":      func(o *options) { o.nat64 = "64:ff9b::/95" },
		"-nat64 not one":  func(o *options) { o.nat64 = "nothing" },
		"-assets missing": func(o *options) { o.assets = t.TempDir() },
	} {
		o := good
		change(&o)
		var out bytes.Buffer
		if err := run(file, o, &out); err == nil {
			t.Errorf("%s: want an error", name)
		}
		if out.Len() != 0 {
			t.Errorf("%s: wrote %q", name, out.String())
		}
	}
}
