package main

import (
	"context"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// diagnostics is the service's answer to "diagnostics" for a start that
// found a crash or not, as serve builds its calls.
func diagnostics(t *testing.T, crashed bool) map[string]any {
	t.Helper()
	logs := engine.NewLogSink(nil, false)
	eng := engine.New(engine.Options{Logs: logs})
	t.Cleanup(func() { eng.Close() })
	h := calls.Handler(calls.Options{Engine: eng, Logs: logs, Version: "test", CoreCrash: crashed})
	d, err := h(context.Background(), "diagnostics", nil)
	if err != nil {
		t.Fatal(err)
	}
	return d.(map[string]any)
}

func TestTheServiceKeepsALastCrash(t *testing.T) {
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })
	// A folder the service makes at its first start, as on macOS.
	dir := filepath.Join(t.TempDir(), "Fortiva VPN")

	// The first start finds no crash and says nothing of one.
	if keepCrash(dir, t.Logf) {
		t.Fatal("a first start reports a crash")
	}
	if _, ok := diagnostics(t, false)["core_crash"]; ok {
		t.Fatal("diagnostics says core_crash after a clean start")
	}
	if info, err := os.Stat(filepath.Join(dir, engine.CrashFile("service"))); err != nil || info.Size() != 0 {
		t.Fatalf("the service's crash file is not ready: %v", err)
	}

	// That run crashes, and its runtime writes the trace.
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("service")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	// The extension's and the app's files are not the service's.
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("extension")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	// The next start keeps the trace as the last crash, and diagnostics
	// says so (until the run's second tunnel start, internal/calls).
	crashed := keepCrash(dir, t.Logf)
	if !crashed {
		t.Fatal("the start after a crash does not report it")
	}
	if d := diagnostics(t, crashed); d["core_crash"] != true {
		t.Fatalf("diagnostics after a crash: %v, want core_crash true", d)
	}
	if b, err := os.ReadFile(filepath.Join(dir, engine.LastCrashFile("service"))); err != nil || !strings.Contains(string(b), "goroutine") {
		t.Fatalf("the last crash was not kept: %v", err)
	}
	if info, err := os.Stat(filepath.Join(dir, engine.CrashFile("service"))); err != nil || info.Size() != 0 {
		t.Fatalf("the crash file is not ready for the next crash: %v", err)
	}

	// A start after a run that ended without a crash says nothing again.
	crashed = keepCrash(dir, t.Logf)
	if crashed {
		t.Fatal("an empty crash file is reported as a crash")
	}
	if _, ok := diagnostics(t, crashed)["core_crash"]; ok {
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
	crashed := keepCrash(filepath.Join(file, "Fortiva VPN"), func(format string, args ...any) {
		logged = append(logged, format)
	})
	if crashed || len(logged) != 1 || !strings.Contains(logged[0], "will not be kept") {
		t.Fatalf("crashed %v, logged %q", crashed, logged)
	}
}
