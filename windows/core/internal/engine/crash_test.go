package engine

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime/debug"
	"strings"
	"testing"
	"time"
)

// crashDirEnv makes the test binary a process that crashes (TestMain): it
// calls CrashOutput on the folder it names, then panics on a goroutine of
// its own, as a bug in the core would.
const crashDirEnv = "FORTIVA_CRASH_TEST_DIR"

// crashChild is the process crashDirEnv makes. It never returns.
func crashChild(dir string) {
	if _, err := CrashOutput(dir, "test"); err != nil {
		os.Exit(3)
	}
	go panic("a bug in the core")
	// The panic ends the process long before this.
	time.Sleep(time.Minute)
	os.Exit(0)
}

// A real crash's trace lands in the file, and the next run keeps it as the
// last crash and says so.
func TestTheNextRunKeepsARealCrash(t *testing.T) {
	dir := t.TempDir()
	// After TempDir, so it runs first: Windows cannot remove the file
	// while the runtime holds its copy, which this closes.
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })
	cmd := exec.Command(os.Args[0], "-test.run=^$")
	cmd.Env = append(os.Environ(), crashDirEnv+"="+dir)
	if err := cmd.Run(); err == nil {
		t.Fatal("the process did not crash")
	} else if exit, ok := err.(*exec.ExitError); ok && exit.ExitCode() == 3 {
		t.Fatal("the crashing process could not set its crash output")
	}

	last, err := CrashOutput(dir, "test")
	if err != nil || !last {
		t.Fatalf("the next run: %v %v, want a last crash", last, err)
	}
	b, err := os.ReadFile(filepath.Join(dir, LastCrashFile("test")))
	if err != nil || !strings.Contains(string(b), "a bug in the core") || !strings.Contains(string(b), "goroutine") {
		t.Fatalf("the last crash file holds %q: %v", b, err)
	}
	if info, err := os.Stat(filepath.Join(dir, CrashFile("test"))); err != nil || info.Size() != 0 {
		t.Fatalf("the crash file is not ready for the next crash: %v", err)
	}
	// Its summary names the panic and the function that made it.
	line, fn := LastCrashSummary(dir, "test")
	if line != "panic: a bug in the core" || !strings.HasPrefix(fn, "github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine.crashChild") {
		t.Fatalf("the summary of a real crash: %q %q", line, fn)
	}

	// A run that ended without a crash leaves an empty file: no crash, and
	// the trace from before stays the last one.
	if last, err := CrashOutput(dir, "test"); err != nil || last {
		t.Fatalf("a clean run: %v %v, want no last crash", last, err)
	}
	if b, err := os.ReadFile(filepath.Join(dir, LastCrashFile("test"))); err != nil || !strings.Contains(string(b), "a bug in the core") {
		t.Fatalf("a clean run lost the last crash: %v", err)
	}
}

// Each process has its own files, so two that share a folder never take
// each other's trace.
func TestEachProcessHasItsOwnCrashFiles(t *testing.T) {
	dir := t.TempDir()
	// After TempDir, so it runs first: Windows cannot remove the file
	// while the runtime holds its copy, which this closes.
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })
	if err := os.WriteFile(filepath.Join(dir, CrashFile("extension")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if last, err := CrashOutput(dir, "app"); err != nil || last {
		t.Fatalf("the app: %v %v, want no last crash", last, err)
	}
	if last, err := CrashOutput(dir, "extension"); err != nil || !last {
		t.Fatalf("the extension: %v %v, want its last crash", last, err)
	}
}
