package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// diagnostics is the service's answer to "diagnostics" for a start that
// found a crash or not, with its summary, as serve builds its calls.
func diagnostics(t *testing.T, crashed bool, line, fn string) map[string]any {
	t.Helper()
	logs := engine.NewLogSink(nil, false)
	eng := engine.New(engine.Options{Logs: logs})
	t.Cleanup(func() { eng.Close() })
	h := calls.Handler(calls.Options{Engine: eng, Logs: logs, Version: "test", CoreCrash: crashed, CoreCrashLine: line, CoreCrashFunc: fn})
	d, err := h(context.Background(), "diagnostics", nil)
	if err != nil {
		t.Fatal(err)
	}
	return d.(map[string]any)
}

func TestTheServiceKeepsALastCrash(t *testing.T) {
	// A folder the service makes at its first start, as on macOS.
	dir := filepath.Join(t.TempDir(), "Fortiva VPN")
	// After TempDir, so it runs first: Windows cannot remove the file
	// while the runtime holds its copy, which this closes.
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })

	// The first start finds no crash and says nothing of one.
	if crashed, line, fn := keepCrash(dir, t.Logf); crashed || line != "" || fn != "" {
		t.Fatalf("a first start reports a crash: %q %q", line, fn)
	}
	if _, ok := diagnostics(t, false, "", "")["core_crash"]; ok {
		t.Fatal("diagnostics says core_crash after a clean start")
	}
	if info, err := os.Stat(filepath.Join(dir, engine.CrashFile("service"))); err != nil || info.Size() != 0 {
		t.Fatalf("the service's crash file is not ready: %v", err)
	}

	// That run crashes, and its runtime writes the trace.
	trace := "panic: dial tcp 192.0.2.10:443: i/o timeout\n\ngoroutine 7 [running]:\n" +
		"github.com/xtls/xray-core/proxy/vless/outbound.(*Handler).Process(0x1400012c000)\n\t/build/handler.go:40 +0x1c\n"
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("service")), []byte(trace), 0o600); err != nil {
		t.Fatal(err)
	}
	// The extension's and the app's files are not the service's.
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("extension")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	// The next start keeps the trace as the last crash, and diagnostics
	// says so, with the summary (until the run's second tunnel start,
	// internal/calls). The log, which the app sends whatever the switch,
	// does not hold the summary.
	var logged []string
	crashed, line, fn := keepCrash(dir, func(format string, args ...any) {
		logged = append(logged, fmt.Sprintf(format, args...))
	})
	if !crashed {
		t.Fatal("the start after a crash does not report it")
	}
	if line != "panic: dial tcp <removed>: i/o timeout" || fn != "github.com/xtls/xray-core/proxy/vless/outbound.(*Handler).Process" {
		t.Fatalf("the summary: %q %q", line, fn)
	}
	if log := strings.Join(logged, "\n"); strings.Contains(log, "dial tcp") || strings.Contains(log, "Process") {
		t.Fatalf("the log holds the summary: %s", log)
	}
	d := diagnostics(t, crashed, line, fn)
	if d["core_crash"] != true || d["core_crash_line"] != line || d["core_crash_func"] != fn {
		t.Fatalf("diagnostics after a crash: %v, want core_crash and its summary", d)
	}
	if b, err := os.ReadFile(filepath.Join(dir, engine.LastCrashFile("service"))); err != nil || !strings.Contains(string(b), "goroutine") {
		t.Fatalf("the last crash was not kept: %v", err)
	}
	if info, err := os.Stat(filepath.Join(dir, engine.CrashFile("service"))); err != nil || info.Size() != 0 {
		t.Fatalf("the crash file is not ready for the next crash: %v", err)
	}

	// A start after a run that ended without a crash says nothing again,
	// although the last crash's file is still there.
	crashed, line, fn = keepCrash(dir, t.Logf)
	if crashed || line != "" || fn != "" {
		t.Fatalf("an empty crash file is reported as a crash: %q %q", line, fn)
	}
	if _, ok := diagnostics(t, crashed, line, fn)["core_crash"]; ok {
		t.Fatal("diagnostics says core_crash after a clean run")
	}
}

// A folder the service cannot write to costs the crash file, not the start.
func TestTheServiceStartsWithoutACrashFolder(t *testing.T) {
	file := filepath.Join(t.TempDir(), "a file")
	if err := os.WriteFile(file, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	var logged []string
	crashed, _, _ := keepCrash(filepath.Join(file, "Fortiva VPN"), func(format string, args ...any) {
		logged = append(logged, format)
	})
	if crashed || len(logged) != 1 || !strings.Contains(logged[0], "will not be kept") {
		t.Fatalf("crashed %v, logged %q", crashed, logged)
	}
}
