package binding

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"runtime"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

func TestBindChecks(t *testing.T) {
	if r := initBinding(t, map[string]any{"process": "app"}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	for _, params := range []any{nil, map[string]any{}, map[string]any{"interface": -1}, map[string]any{"interface": 1, "other": true}} {
		if r := call(t, "bindChecks", params); r.OK || r.Error.Code != "BAD_REQUEST" {
			t.Errorf("bindChecks %v: %+v %s", params, r.Error, r.Result)
		}
	}
	if r := call(t, "bindChecks", map[string]any{"interface": 0}); !r.OK || string(r.Result) != `{"aroundTunnel":false,"bound":false}` {
		t.Fatalf("interface 0: %+v %s", r.Error, r.Result)
	}
	if engine.CheckInterface() != 0 {
		t.Fatal("interface 0 left the checks bound")
	}

	lo, err := net.InterfaceByName(loopbackName())
	if err != nil {
		t.Skip("no loopback interface by that name")
	}
	r := call(t, "bindChecks", map[string]any{"interface": lo.Index})
	if runtime.GOOS != "darwin" {
		if r.OK {
			t.Fatalf("bound on %s, which cannot bind: %s", runtime.GOOS, r.Result)
		}
		return
	}
	if !r.OK || string(r.Result) != `{"aroundTunnel":false,"bound":true}` {
		t.Fatalf("lo0, which has no way out: %+v %s", r.Error, r.Result)
	}
	if engine.CheckInterface() != lo.Index {
		t.Fatalf("bound to %d, want %d", engine.CheckInterface(), lo.Index)
	}
	// A new init starts unbound.
	initBinding(t, map[string]any{"process": "app"})
	if engine.CheckInterface() != 0 {
		t.Fatal("init left the checks bound")
	}
}

func loopbackName() string {
	if runtime.GOOS == "darwin" {
		return "lo0"
	}
	return "lo"
}

func TestMemory(t *testing.T) {
	if r := initBinding(t, nil); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	r := call(t, "memory", nil)
	if !r.OK {
		t.Fatalf("memory: %+v", r.Error)
	}
	var m map[string]float64
	if err := json.Unmarshal(r.Result, &m); err != nil {
		t.Fatalf("not numbers: %s", r.Result)
	}
	if len(m) != 4 {
		t.Errorf("want heap_mib, stacks_mib, go_mib and goroutines: %s", r.Result)
	}
	if m["heap_mib"] <= 0 || m["stacks_mib"] <= 0 || m["goroutines"] < 1 || m["go_mib"] < m["heap_mib"] {
		t.Errorf("readings that cannot be: %s", r.Result)
	}
	if m["heap_mib"]*10 != float64(int(m["heap_mib"]*10)) {
		t.Errorf("MiB should have one decimal: %v", m["heap_mib"])
	}
}

// A memory reading on the iOS core carries the TUN inbound's counts under
// the keys the extension reads (TunnelRecord.noteGoMemory). With no tunnel
// up, as in TestMemory, it carries none.
func TestMemoryCarriesTheTunnelsCounts(t *testing.T) {
	out := map[string]any{}
	tcpCounts(out, engine.TCPCounts{Open: 224, Refused: 31, LimitClosed: 48})
	raw, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	if string(raw) != `{"limit_closed":48,"syn_refused":31,"tcp_open":224}` {
		t.Errorf("the counts read %s", raw)
	}
}

// trimMemory answers what it closed, takes its two optional numbers, and
// refuses anything else. With no tunnel up it closes nothing. The closing
// itself is engine.Engine.CloseIdle's, tested in the engine on the iOS
// core's TUN inbound (trim_darwin_test.go).
func TestTrimMemory(t *testing.T) {
	if r := initBinding(t, nil); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	for _, params := range []any{nil, map[string]any{"idleSeconds": 0, "most": 5}, map[string]any{"most": 0}} {
		r := call(t, "trimMemory", params)
		if !r.OK {
			t.Fatalf("trimMemory %v: %+v", params, r.Error)
		}
		var m map[string]int
		if err := json.Unmarshal(r.Result, &m); err != nil {
			t.Fatalf("not numbers: %s", r.Result)
		}
		if len(m) != 2 || m["closed"] != 0 || m["open"] != 0 {
			t.Errorf("trimMemory %v with no tunnel: %s, want closed and open 0", params, r.Result)
		}
	}
	for _, params := range []any{
		map[string]any{"idleSeconds": -1},
		map[string]any{"most": -1},
		map[string]any{"idle": 10},
		map[string]any{"most": "all"},
	} {
		if r := call(t, "trimMemory", params); r.OK || r.Error.Code != "BAD_REQUEST" {
			t.Errorf("trimMemory took %v: %s", params, r.Result)
		}
	}
}

// trimMemory's parameters as the engine gets them: the extension sends
// none, so the defaults decide which connections a trim ends. Seconds
// become seconds: a connection that carried a byte a moment ago must
// never count as idle.
func TestTrimMemoryParams(t *testing.T) {
	for _, c := range []struct {
		params string
		idle   time.Duration
		most   int
	}{
		{"", 10 * time.Second, 56},
		{"null", 10 * time.Second, 56},
		{"{}", 10 * time.Second, 56},
		{`{"idleSeconds": 3}`, 3 * time.Second, 56},
		{`{"most": 7}`, 10 * time.Second, 7},
		{`{"idleSeconds": 0, "most": 0}`, 0, 0},
	} {
		idle, most, err := trimParams(json.RawMessage(c.params))
		if err != nil || idle != c.idle || most != c.most {
			t.Errorf("trimParams(%s) = %v, %d, %v; want %v and %d", c.params, idle, most, err, c.idle, c.most)
		}
	}
	for _, params := range []string{`{"idleSeconds": -1}`, `{"most": -1}`, `{"idle": 10}`, `{"most": "all"}`} {
		if _, _, err := trimParams(json.RawMessage(params)); err == nil {
			t.Errorf("trimParams took %s", params)
		}
	}
}

// The checks' resolver keeps only IPv6 answers on a network without IPv4,
// as the tunnel's own lookups do, and asks the system's resolvers when the
// interface's own give nothing.
func TestCheckResolver(t *testing.T) {
	if r := initBinding(t, map[string]any{"process": "app"}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	lo, err := net.InterfaceByName(loopbackName())
	if err != nil {
		t.Skip("no loopback interface by that name")
	}
	resolve := checkResolver(lo.Index)
	addrs, err := resolve(context.Background(), "localhost")
	if err != nil || len(addrs) == 0 {
		t.Fatalf("localhost: %v %v", addrs, err)
	}
	for _, a := range addrs {
		if !a.IsLoopback() {
			t.Errorf("localhost gave %s", a)
		}
	}
	call(t, "setNat64", map[string]any{"ipv4": false})
	addrs, err = resolve(context.Background(), "localhost")
	if err != nil {
		t.Fatal(err)
	}
	has6 := false
	for _, a := range addrs {
		has6 = has6 || a.Is6()
	}
	for _, a := range addrs {
		if has6 && a.Is4() {
			t.Errorf("an IPv4 answer kept on a network without IPv4: %v", addrs)
		}
	}
	if _, err := resolve(context.Background(), "door.invalid"); err == nil {
		t.Error("a name that resolves nowhere gave an answer")
	}
}

// On a Mac the scoped lookup itself answers: localhost on lo0, through
// the system's DNS service.
func TestLookupOnInterface(t *testing.T) {
	if !haveScopedLookup {
		if _, err := lookupOnInterface(context.Background(), "localhost", 1); err == nil {
			t.Fatal("a build with no scoped lookup answered one")
		}
		return
	}
	lo, err := net.InterfaceByName("lo0")
	if err != nil {
		t.Skip("no lo0")
	}
	addrs, err := lookupOnInterface(context.Background(), "localhost", lo.Index)
	if err != nil {
		t.Fatalf("localhost on lo0: %v", err)
	}
	want := map[netip.Addr]bool{netip.MustParseAddr("127.0.0.1"): false}
	for _, a := range addrs {
		if _, ok := want[a]; ok {
			want[a] = true
		}
	}
	if !want[netip.MustParseAddr("127.0.0.1")] {
		t.Errorf("localhost on lo0 gave %v", addrs)
	}
	if _, err := lookupOnInterface(context.Background(), "localhost", 0); err == nil {
		t.Error("no interface should be refused")
	}
}

// reach is the app's control fetch: a site that answers 204 passes, a
// closed port does not, and a request the fetch cannot make is refused
// as a bad request, as are fields it does not know.
func TestReach(t *testing.T) {
	if r := initBinding(t, map[string]any{"process": "app"}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	defer srv.Close()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	closed := "http://" + l.Addr().String() + "/generate_204"
	l.Close()

	r := call(t, "reach", map[string]any{"urls": []string{closed, srv.URL + "/generate_204"}, "timeoutMs": 2000, "answer": "204"})
	var out struct {
		OK  bool   `json:"ok"`
		URL string `json:"url"`
		Ms  *int64 `json:"ms"`
	}
	if !r.OK || json.Unmarshal(r.Result, &out) != nil || !out.OK || out.URL != srv.URL+"/generate_204" || out.Ms == nil {
		t.Fatalf("a site that answers: %+v %s", r.Error, r.Result)
	}
	r = call(t, "reach", map[string]any{"urls": []string{closed}, "timeoutMs": 1000})
	if !r.OK || json.Unmarshal(r.Result, &out) != nil || out.OK {
		t.Fatalf("a closed port: %+v %s", r.Error, r.Result)
	}
	for _, params := range []any{nil, map[string]any{"urls": []string{}}, map[string]any{"urls": []string{"file:///etc/hosts"}},
		map[string]any{"urls": []string{srv.URL}, "answer": "200"}, map[string]any{"urls": []string{srv.URL}, "other": true}} {
		if r := call(t, "reach", params); r.OK || r.Error.Code != "BAD_REQUEST" {
			t.Errorf("reach %v: %+v %s", params, r.Error, r.Result)
		}
	}
}
