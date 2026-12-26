package fortivacore

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime/debug"
	"strings"
	"testing"
	"time"
)

// crashDirEnv makes the test binary a process that crashes (TestMain): it
// calls KeepCrash on the folder it names, then panics on a goroutine of its
// own, as a bug in the core would. crashMessageEnv is the panic's message.
const (
	crashDirEnv     = "FORTIVA_CRASH_TEST_DIR"
	crashMessageEnv = "FORTIVA_CRASH_TEST_MESSAGE"
)

// crashChild is the process crashDirEnv makes. It never returns.
func crashChild(dir string) {
	var k keptCrash
	if err := json.Unmarshal([]byte(KeepCrash(dir)), &k); err != nil || !k.Kept {
		os.Exit(3)
	}
	go panic(os.Getenv(crashMessageEnv))
	// The panic ends the process long before this.
	time.Sleep(time.Minute)
	os.Exit(0)
}

// crashAChild runs a process that keeps its crashes in dir and then
// crashes with message.
func crashAChild(t *testing.T, dir, message string) {
	t.Helper()
	cmd := exec.Command(os.Args[0], "-test.run=^$")
	cmd.Env = append(os.Environ(), crashDirEnv+"="+dir, crashMessageEnv+"="+message)
	if err := cmd.Run(); err == nil {
		t.Fatal("the process did not crash")
	} else if exit, ok := err.(*exec.ExitError); ok && exit.ExitCode() == 3 {
		t.Fatal("the crashing process could not set its crash output")
	}
}

func keepCrash(t *testing.T, dir string) keptCrash {
	t.Helper()
	answer := KeepCrash(dir)
	var k keptCrash
	if err := json.Unmarshal([]byte(answer), &k); err != nil {
		t.Fatalf("KeepCrash answered %q: %v", answer, err)
	}
	return k
}

// A real crash's trace lands in the file, and the next run keeps it as the
// last crash and says so, with its summary.
func TestTheNextRunKeepsARealCrash(t *testing.T) {
	dir := t.TempDir()
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })

	// The first run finds no crash.
	if k := keepCrash(t, dir); k.Crash || !k.Kept || k.Line != "" || k.Func != "" {
		t.Fatalf("a first run: %+v", k)
	}
	crashAChild(t, dir, "a bug in the core")

	k := keepCrash(t, dir)
	if !k.Crash || !k.Kept {
		t.Fatalf("the next run: %+v, want a last crash", k)
	}
	if k.Line != "panic: a bug in the core" ||
		!strings.HasPrefix(k.Func, "github.com/fortiva/fortiva-vpn-mobile/android/core/fortivacore.crashChild") {
		t.Fatalf("the summary of a real crash: %q %q", k.Line, k.Func)
	}
	b, err := os.ReadFile(filepath.Join(dir, "core-crash-tunnel-last.txt"))
	if err != nil || !strings.Contains(string(b), "a bug in the core") || !strings.Contains(string(b), "goroutine") {
		t.Fatalf("the last crash file holds %q: %v", b, err)
	}
	if info, err := os.Stat(filepath.Join(dir, "core-crash-tunnel.txt")); err != nil || info.Size() != 0 {
		t.Fatalf("the crash file is not ready for the next crash: %v", err)
	}

	// A run that ended without a crash leaves an empty file: no crash, and
	// the trace from before stays the last one.
	if k := keepCrash(t, dir); k.Crash || !k.Kept || k.Line != "" || k.Func != "" {
		t.Fatalf("a clean run: %+v, want no last crash", k)
	}
	if b, err := os.ReadFile(filepath.Join(dir, "core-crash-tunnel-last.txt")); err != nil || !strings.Contains(string(b), "a bug in the core") {
		t.Fatalf("a clean run lost the last crash: %v", err)
	}
}

// The summary of a real crash takes out the address its message names.
// The whole trace keeps it, and stays on the phone.
func TestTheSummaryOfARealCrashNamesNoAddress(t *testing.T) {
	dir := t.TempDir()
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })
	crashAChild(t, dir, "dial tcp 192.0.2.10:443 via door.example.net: i/o timeout")

	k := keepCrash(t, dir)
	if !k.Crash || k.Line != "panic: dial tcp <removed> via <removed>: i/o timeout" {
		t.Fatalf("the summary: %+v", k)
	}
	if strings.Contains(k.Line+k.Func, "192.0.2") || strings.Contains(k.Line+k.Func, "example") {
		t.Fatalf("the summary names the address: %+v", k)
	}
}

// A folder the core cannot write to costs the crash file, not the start.
func TestKeepCrashWithoutAFolder(t *testing.T) {
	file := filepath.Join(t.TempDir(), "a file")
	if err := os.WriteFile(file, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if k := keepCrash(t, filepath.Join(file, "files")); k.Crash || k.Kept {
		t.Fatalf("no folder: %+v", k)
	}
}

// Each process has its own files, so two that share a folder never take
// each other's trace.
func TestEachProcessHasItsOwnCrashFiles(t *testing.T) {
	dir := t.TempDir()
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })
	if err := os.WriteFile(filepath.Join(dir, crashFile("extension")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if last, err := crashOutput(dir, "app"); err != nil || last {
		t.Fatalf("the app: %v %v, want no last crash", last, err)
	}
	if last, err := crashOutput(dir, "extension"); err != nil || !last {
		t.Fatalf("the extension: %v %v, want its last crash", last, err)
	}
}

// crash_summary.go is engine.CrashSummary of the other platforms' core,
// with the names that are exported there unexported here. A change to one
// copy and not the other would make Android's summary leave out other
// things.
func TestTheSummaryIsTheOneOfTheOtherCores(t *testing.T) {
	other, err := os.ReadFile("../../../windows/core/internal/engine/crash_summary.go")
	if os.IsNotExist(err) {
		t.Skip("no windows/core next to this module")
	}
	if err != nil {
		t.Fatal(err)
	}
	ours, err := os.ReadFile("crash_summary.go")
	if err != nil {
		t.Fatal(err)
	}
	// From the imports on: the comment at the top says where each copy is
	// used.
	code := func(b []byte) string {
		s := string(b)
		i := strings.Index(s, "\nimport (")
		if i < 0 {
			t.Fatal("no import block")
		}
		return s[i:]
	}
	want := code(other)
	for _, name := range []string{"LastCrashSummary", "CrashSummary", "LastCrashFile", "CrashOutput"} {
		want = regexp.MustCompile(`\b`+name+`\b`).ReplaceAllString(want, strings.ToLower(name[:1])+name[1:])
	}
	if got := code(ours); got != want {
		t.Fatal("crash_summary.go differs from windows/core/internal/engine/crash_summary.go: change both copies together")
	}
}
