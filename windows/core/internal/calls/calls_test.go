package calls

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

func handler(ios bool) control.Handler {
	logs := engine.NewLogSink(nil, false)
	return Handler(Options{
		Engine:  engine.New(engine.Options{Logs: logs}),
		Logs:    logs,
		Version: "test",
		Place:   func() map[string]any { return map[string]any{"time_zone": "UTC"} },
		IOS:     ios,
	})
}

func code(err error) string {
	var coded *control.Error
	if errors.As(err, &coded) {
		return coded.Code
	}
	return ""
}

func TestEachPlatformHasItsOwnCalls(t *testing.T) {
	ctx := context.Background()
	desktop, ios := handler(false), handler(true)
	for _, m := range []string{"prepare", "stop", "networkChanged", "selfCheck", "selfCheckCancel"} {
		if _, err := desktop(ctx, m, nil); code(err) != control.CodeUnknownMethod {
			t.Errorf("desktop %s: %v, want %s", m, err, control.CodeUnknownMethod)
		}
	}
	// The iOS binding answers "reach" itself, before its handler.
	for _, m := range []string{"connect", "watch", "disconnect", "place", "reach"} {
		if _, err := ios(ctx, m, nil); code(err) != control.CodeUnknownMethod {
			t.Errorf("iOS %s: %v, want %s", m, err, control.CodeUnknownMethod)
		}
	}
	for _, h := range []control.Handler{desktop, ios} {
		for _, m := range []string{"hello", "status", "tunnelStats", "diagnostics", "logs"} {
			if _, err := h(ctx, m, nil); err != nil {
				t.Errorf("%s: %v", m, err)
			}
		}
	}
	if got, err := desktop(ctx, "place", nil); err != nil || got.(map[string]any)["time_zone"] != "UTC" {
		t.Errorf("desktop place: %v %v", got, err)
	}
	// disconnect takes the app's word for why, and refuses a field it does
	// not have (cmd/fortiva-core's stop tests run it on a tunnel).
	for _, params := range []json.RawMessage{nil, json.RawMessage(`{}`), json.RawMessage(`{"reason":"user"}`), json.RawMessage(`{"reason":"stalled"}`)} {
		if got, err := desktop(ctx, "disconnect", params); err != nil || got.(engine.Status).State != engine.Disconnected {
			t.Errorf("disconnect %s: %v %v", params, got, err)
		}
	}
	if _, err := desktop(ctx, "disconnect", json.RawMessage(`{"reasn":"user"}`)); code(err) != control.CodeBadRequest {
		t.Errorf("disconnect with a misspelt field: %v, want %s", err, control.CodeBadRequest)
	}
}

func TestIOSCalls(t *testing.T) {
	ctx := context.Background()
	ios := handler(true)

	_, err := ios(ctx, "prepare", json.RawMessage(`{"link":"not a link"}`))
	if code(err) != control.CodeInvalidLink {
		t.Fatalf("prepare with a bad link: %v, want %s", err, control.CodeInvalidLink)
	}
	_, err = ios(ctx, "prepare", json.RawMessage(`{"link":"vless://x","speling":1}`))
	if code(err) != control.CodeBadRequest {
		t.Fatalf("prepare with an unknown field: %v, want %s", err, control.CodeBadRequest)
	}
	got, err := ios(ctx, "stop", nil)
	if err != nil || got.(engine.Status).State != engine.Disconnected {
		t.Fatalf("stop: %v %v", got, err)
	}
	if got, err := ios(ctx, "networkChanged", nil); got != nil || err != nil {
		t.Fatalf("networkChanged: %v %v", got, err)
	}
	// The tunnel's own check, with no tunnel up, with and without a
	// network, and refusing a field it does not have.
	for _, params := range []json.RawMessage{nil, json.RawMessage(`{"online":false}`), json.RawMessage(`{"online":true}`)} {
		got, err := ios(ctx, "selfCheck", params)
		if err != nil || got.(engine.SelfCheckResult).Result != engine.SelfCheckDown {
			t.Fatalf("selfCheck %s with no tunnel: %v %v, want %s", params, got, err, engine.SelfCheckDown)
		}
	}
	if _, err := ios(ctx, "selfCheck", json.RawMessage(`{"onlne":true}`)); code(err) != control.CodeBadRequest {
		t.Fatalf("selfCheck with an unknown field: %v, want %s", err, control.CodeBadRequest)
	}
	// Its cancel, with no check under way, takes no parameters.
	for _, params := range []json.RawMessage{nil, json.RawMessage(`null`), json.RawMessage(`{}`)} {
		got, err := ios(ctx, "selfCheckCancel", params)
		if err != nil || got.(map[string]any)["cancelled"] != false {
			t.Fatalf("selfCheckCancel %s with no tunnel: %v %v, want cancelled false", params, got, err)
		}
	}
	if _, err := ios(ctx, "selfCheckCancel", json.RawMessage(`{"online":true}`)); code(err) != control.CodeBadRequest {
		t.Fatalf("selfCheckCancel with a field: %v, want %s", err, control.CodeBadRequest)
	}
	if _, err := ios(ctx, "checkLink", json.RawMessage(`{"link":"not a link"}`)); code(err) != control.CodeInvalidLink {
		t.Fatalf("checkLink with a bad link: %v, want %s", err, control.CodeInvalidLink)
	}
	// A readable link is read and not dialled: 192.0.2.1 is a documentation
	// address nothing answers on.
	good := `{"link":"vless://00000000-0000-4000-8000-000000000001@192.0.2.1:443?security=tls&sni=example.net&type=ws&path=%2F#x"}`
	if got, err := ios(ctx, "checkLink", json.RawMessage(good)); err != nil || got.(map[string]any)["readable"] != true {
		t.Fatalf("checkLink with a good link: %v %v", got, err)
	}
	if _, err := handler(false)(ctx, "checkLink", json.RawMessage(good)); code(err) != control.CodeUnknownMethod {
		t.Fatalf("desktop checkLink: %v, want %s", err, control.CodeUnknownMethod)
	}
	if got, err := ios(ctx, "realPing", json.RawMessage(`{"link":"not a link"}`)); err != nil || got.(int64) != -1 {
		t.Fatalf("realPing with a bad link: %v %v, want -1", got, err)
	}
}

// The door checks take the arguments the app sends to Android besides the
// link, on the desktop pipe and on iOS alike, and still refuse a field
// they do not have.
func TestTheChecksTakeTheAppsArguments(t *testing.T) {
	// The timed check needs the engine's dialer, which the desktop service
	// and the iOS binding put in place as they start.
	engine.InstallDoorTrace()
	ctx := context.Background()
	params := json.RawMessage(`{"link":"not a link","doorOutbound":"{\"outbound\":{}}","splitter":"tlshello,10-20,1-2","timeoutMs":1000,"timed":true}`)
	for _, ios := range []bool{false, true} {
		h := handler(ios)
		got, err := h(ctx, "realPingDetail", params)
		if err != nil {
			t.Fatalf("ios %v: realPingDetail with the app's arguments: %v", ios, err)
		}
		if detail := got.(map[string]any); detail["ms"] != int64(-1) || detail["error"] != "link could not be read" || detail["timed"] != true {
			t.Errorf("ios %v: %v", ios, detail)
		}
		if got, err := h(ctx, "realPing", params); err != nil || got.(int64) != -1 {
			t.Errorf("ios %v: realPing with the app's arguments: %v %v", ios, got, err)
		}
		if _, err := h(ctx, "realPing", json.RawMessage(`{"link":"x","timeout":1000}`)); code(err) != control.CodeBadRequest {
			t.Errorf("ios %v: a misspelt field: %v, want %s", ios, err, control.CodeBadRequest)
		}
	}
}

// realPingConfig is the iOS app's: it takes the arguments the app sends to
// Android, refuses a field it does not have, and answers "refused" for a
// check that did not run. The desktop pipe does not have it.
func TestRealPingConfigIsAnIOSCall(t *testing.T) {
	ctx := context.Background()
	ios := handler(true)
	params := json.RawMessage(`{"config":"not json","url":"https://probe.example/generate_204","timeoutMs":3000,"splitter":"tlshello,10-20,1-2","timed":true}`)
	got, err := ios(ctx, "realPingConfig", params)
	if err != nil {
		t.Fatalf("realPingConfig with the app's arguments: %v", err)
	}
	if detail := got.(map[string]any); detail["ms"] != int64(-1) || detail["refused"] != true || detail["error"] != "config could not be read" {
		t.Errorf("a config that is not JSON: %v", detail)
	}
	if got, err := ios(ctx, "realPingConfig", json.RawMessage(`{"config":"{}","url":"https://probe.example/","timeoutMs":3000}`)); err != nil || got.(map[string]any)["refused"] != true {
		t.Errorf("a config with no outbounds: %v %v", got, err)
	}
	if _, err := ios(ctx, "realPingConfig", json.RawMessage(`{"config":"{}","timeout":3000}`)); code(err) != control.CodeBadRequest {
		t.Errorf("a misspelt field: %v, want %s", err, control.CodeBadRequest)
	}
	if _, err := handler(false)(ctx, "realPingConfig", params); code(err) != control.CodeUnknownMethod {
		t.Errorf("desktop realPingConfig: %v, want %s", err, control.CodeUnknownMethod)
	}
	// realPingDetail takes the url too.
	detail, err := ios(ctx, "realPingDetail", json.RawMessage(`{"link":"not a link","url":"ftp://probe.example/"}`))
	if err != nil || detail.(map[string]any)["ms"] != int64(-1) {
		t.Errorf("realPingDetail with a url: %v %v", detail, err)
	}
}

// After a crash, the service says core_crash through the first tunnel
// start of its run, the start's end included, and stops at the second
// start, as the iOS extension's record of one start does. A link the
// engine refuses starts nothing. The crash's summary comes and goes with
// the flag, and never comes without it.
func TestCoreCrashCoversTheFirstTunnelStartAfterACrash(t *testing.T) {
	// 192.0.2.1 is a documentation address nothing answers on: the starts
	// begin and never connect.
	link := json.RawMessage(`{"link":"vless://00000000-0000-4000-8000-000000000001@192.0.2.1:443?security=tls&sni=example.net&type=ws&path=%2F#x"}`)
	for _, crashed := range []bool{false, true} {
		t.Run(fmt.Sprintf("crashed=%v", crashed), func(t *testing.T) {
			ctx := context.Background()
			logs := engine.NewLogSink(nil, false)
			eng := engine.New(engine.Options{Logs: logs})
			t.Cleanup(func() { eng.Close() })
			desktop := Handler(Options{Engine: eng, Logs: logs, CoreCrash: crashed,
				CoreCrashLine: "fatal error: out of memory", CoreCrashFunc: "main.main"})
			says := func(when string, want bool) {
				t.Helper()
				d, err := desktop(ctx, "diagnostics", nil)
				if err != nil {
					t.Fatal(err)
				}
				for key, value := range map[string]any{
					"core_crash":      true,
					"core_crash_line": "fatal error: out of memory",
					"core_crash_func": "main.main",
				} {
					if got, ok := d.(map[string]any)[key]; ok != want || (ok && got != value) {
						t.Fatalf("%s: %s %v, want it %v", when, key, got, want)
					}
				}
			}
			call := func(method string, params json.RawMessage) {
				t.Helper()
				if _, err := desktop(ctx, method, params); err != nil {
					t.Fatalf("%s: %v", method, err)
				}
			}

			says("before a start", crashed)
			for range 2 {
				if _, err := desktop(ctx, "connect", json.RawMessage(`{"link":"not a link"}`)); code(err) != control.CodeInvalidLink {
					t.Fatalf("connect with a bad link: %v, want %s", err, control.CodeInvalidLink)
				}
			}
			says("after two links the engine refused", crashed)
			call("connect", link)
			says("in the first start", crashed)
			call("disconnect", nil)
			says("after the first start ended", crashed)
			call("connect", link)
			says("in the second start", false)
			call("disconnect", nil)
			says("after the second start ended", false)
		})
	}
}

// A crash whose trace gave no summary says core_crash alone.
func TestCoreCrashWithoutASummary(t *testing.T) {
	logs := engine.NewLogSink(nil, false)
	eng := engine.New(engine.Options{Logs: logs})
	t.Cleanup(func() { eng.Close() })
	d, err := Handler(Options{Engine: eng, Logs: logs, CoreCrash: true})(context.Background(), "diagnostics", nil)
	if err != nil {
		t.Fatal(err)
	}
	m := d.(map[string]any)
	if m["core_crash"] != true {
		t.Fatalf("diagnostics %v, want core_crash", m)
	}
	for _, key := range []string{"core_crash_line", "core_crash_func"} {
		if v, ok := m[key]; ok {
			t.Fatalf("%s %q without a summary", key, v)
		}
	}
}

// fakeEnds stands in for the desktop service's store (tunnelend.Store).
type fakeEnds struct {
	ends  []map[string]any
	filed [][]string
}

func (f *fakeEnds) Unfiled() []map[string]any { return f.ends }
func (f *fakeEnds) Filed(ids []string)        { f.filed = append(f.filed, ids) }

func TestTheServiceGivesTheEndsTheAppHasNotFiled(t *testing.T) {
	ctx := context.Background()
	logs := engine.NewLogSink(nil, false)
	end := map[string]any{"id": "1797847200000", "ended_ms": int64(1797847295000), "ran_s": int64(95), "reason": "signed_out"}
	store := &fakeEnds{ends: []map[string]any{end}}
	desktop := Handler(Options{Engine: engine.New(engine.Options{Logs: logs}), Logs: logs, Ends: store})

	got, err := desktop(ctx, "tunnelEnds", nil)
	if err != nil || !reflect.DeepEqual(got, []map[string]any{end}) {
		t.Fatalf("tunnelEnds: %v %v", got, err)
	}
	if _, err := desktop(ctx, "tunnelEndsFiled", json.RawMessage(`{"ids":["1797847200000"]}`)); err != nil {
		t.Fatalf("tunnelEndsFiled: %v", err)
	}
	if want := [][]string{{"1797847200000"}}; !reflect.DeepEqual(store.filed, want) {
		t.Fatalf("filed %q, want %q", store.filed, want)
	}
	if _, err := desktop(ctx, "tunnelEndsFiled", json.RawMessage(`{"id":"1"}`)); code(err) != control.CodeBadRequest {
		t.Fatalf("tunnelEndsFiled with a field it does not have: %v, want %s", err, control.CodeBadRequest)
	}

	// A service that keeps no ends, as a run by hand, and the iOS binding,
	// do not have the calls, so the app reads nothing.
	for _, h := range []control.Handler{handler(false), handler(true)} {
		for _, m := range []string{"tunnelEnds", "tunnelEndsFiled"} {
			if _, err := h(ctx, m, nil); code(err) != control.CodeUnknownMethod {
				t.Errorf("%s without a store: %v, want %s", m, err, control.CodeUnknownMethod)
			}
		}
	}
}

// fakeKeeper stands in for the desktop service's keeper (keeper.Keeper).
type fakeKeeper struct {
	got []string
	err error
}

func (f *fakeKeeper) ReportAs(params json.RawMessage) error {
	f.got = append(f.got, string(params))
	return f.err
}

func TestTheServiceTakesWhomItsBeatsAreFor(t *testing.T) {
	ctx := context.Background()
	logs := engine.NewLogSink(nil, false)
	keep := &fakeKeeper{}
	desktop := Handler(Options{Engine: engine.New(engine.Options{Logs: logs}), Logs: logs, Keeper: keep})

	params := json.RawMessage(`{"deviceId":"00000000-0000-4000-8000-000000000001","apiBase":"https://api.example.test"}`)
	if got, err := desktop(ctx, "reportAs", params); err != nil || got != nil {
		t.Fatalf("reportAs: %v %v", got, err)
	}
	if _, err := desktop(ctx, "reportAs", nil); err != nil {
		t.Fatalf("reportAs with nothing: %v", err)
	}
	if want := []string{string(params), ""}; !reflect.DeepEqual(keep.got, want) {
		t.Fatalf("the keeper got %q, want %q", keep.got, want)
	}
	keep.err = control.Errorf(control.CodeNotConnected, "no tunnel")
	if _, err := desktop(ctx, "reportAs", params); code(err) != control.CodeNotConnected {
		t.Fatalf("reportAs the keeper refused: %v, want %s", err, control.CodeNotConnected)
	}

	// A run by hand sends no beats, and the iOS binding has no keeper: the
	// app's call is unknown there, and it ignores that.
	for _, h := range []control.Handler{handler(false), handler(true)} {
		if _, err := h(ctx, "reportAs", params); code(err) != control.CodeUnknownMethod {
			t.Errorf("reportAs without a keeper: %v, want %s", err, control.CodeUnknownMethod)
		}
	}
}

// The desktop service makes the app's control fetch as the iOS binding
// does: the same parameters and the same answer, and a request it cannot
// make refused.
func TestTheServiceAnswersReach(t *testing.T) {
	ctx := context.Background()
	site := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	defer site.Close()
	desktop := handler(false)

	got, err := desktop(ctx, "reach", json.RawMessage(`{"urls":["`+site.URL+`/generate_204"],"timeoutMs":2000,"answer":"204"}`))
	if err != nil {
		t.Fatalf("reach: %v", err)
	}
	out := got.(map[string]any)
	if out["ok"] != true || out["url"] != site.URL+"/generate_204" {
		t.Fatalf("reach of a site that answers: %v", out)
	}
	if _, ok := out["ms"].(int64); !ok {
		t.Fatalf("no ms: %v", out)
	}
	for _, params := range []string{`{"urls":[]}`, `{"urls":["ftp://192.0.2.1/"]}`, `{"urls":["http://192.0.2.1/"],"answer":"200"}`, `{"url":"http://192.0.2.1/"}`} {
		if _, err := desktop(ctx, "reach", json.RawMessage(params)); code(err) != control.CodeBadRequest {
			t.Errorf("reach %s: %v, want %s", params, err, control.CodeBadRequest)
		}
	}
}

// "hello" says the checks go around the tunnel only where the service was
// told so, so an app knows an older service by its silence.
func TestHelloSaysWhetherTheChecksGoAroundTheTunnel(t *testing.T) {
	ctx := context.Background()
	logs := engine.NewLogSink(nil, false)
	around := Handler(Options{Engine: engine.New(engine.Options{Logs: logs}), Logs: logs, Version: "test", ChecksAroundTunnel: true})
	got, err := around(ctx, "hello", nil)
	if err != nil || got.(map[string]any)["checksAroundTunnel"] != true {
		t.Fatalf("hello where the checks go around: %v %v", got, err)
	}
	for _, h := range []control.Handler{handler(false), handler(true)} {
		got, err := h(ctx, "hello", nil)
		if _, said := got.(map[string]any)["checksAroundTunnel"]; err != nil || said {
			t.Errorf("hello where nobody said so: %v %v", got, err)
		}
	}
}
