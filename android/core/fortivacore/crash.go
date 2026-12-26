package fortivacore

// The trace of a crash of the tunnel's process (clients issue #627).
//
// A Go crash in libgojni.so ends the whole process with SIGABRT. The Go
// runtime writes the crash's trace to stderr and to logcat, which Android
// forgets within minutes, so nothing on the phone said why the core
// crashed. KeepCrash sends a copy of the trace to a file in the app's
// files folder, and the next start of the process reads it.
//
// This is engine.CrashOutput of the Windows, macOS, router and iOS core
// (windows/core/internal/engine/crash.go), ported, because this module
// cannot import windows/core/internal. The file names are the same.
//
// Psiphon's psi package, in the same libgojni.so, can point the crash
// output elsewhere (psi.ConfigureCrashHandling) or turn it off
// (psi.ResetCrashHandling). Nothing else in Psiphon, Xray-core or
// AndroidLibXrayLite calls debug.SetCrashOutput, and the app never calls
// those two, so the file KeepCrash sets stays set while Psiphon runs.

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime/debug"
)

// crashProcess names the files of the tunnel's process
// (:RunSoLibV2RayDaemon), the only process that calls KeepCrash.
const crashProcess = "tunnel"

// crashFile is where the Go runtime writes the trace of a crash that ends
// process, in the folder crashOutput is given. At the next crashOutput of
// the same process a non-empty one is renamed to lastCrashFile and
// crashOutput reports it. The trace stays on the phone.
func crashFile(process string) string { return "core-crash-" + process + ".txt" }

// lastCrashFile is where crashOutput keeps the trace of process's last
// crash.
func lastCrashFile(process string) string { return "core-crash-" + process + "-last.txt" }

// crashOutput sends the trace of a crash of process to its crashFile in
// dir, keeping a trace an earlier run left as its lastCrashFile. It reports
// whether there was one, also when the new file then fails. dir must exist.
func crashOutput(dir, process string) (bool, error) {
	path := filepath.Join(dir, crashFile(process))
	last := false
	if info, err := os.Stat(path); err == nil && info.Size() > 0 {
		if err := os.Rename(path, filepath.Join(dir, lastCrashFile(process))); err != nil {
			return false, err
		}
		last = true
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return last, err
	}
	// The runtime keeps its own copy of the descriptor.
	defer f.Close()
	return last, debug.SetCrashOutput(f, debug.CrashOptions{})
}

// keptCrash is KeepCrash's answer.
type keptCrash struct {
	// Crash says the process's previous run ended on a crash.
	Crash bool `json:"crash"`
	// Line and Func are that crash's crashSummary, each left out when
	// empty.
	Line string `json:"line,omitempty"`
	Func string `json:"func,omitempty"`
	// Kept is false when the crash output could not be set, so a crash of
	// this run leaves no trace.
	Kept bool `json:"kept"`
}

// KeepCrash sends the trace of a crash of the tunnel's process to
// core-crash-tunnel.txt in dir, the app's files folder, and keeps a trace
// the process's previous run left there as core-crash-tunnel-last.txt.
// Call it in the tunnel's process before the core starts, at every
// Libv2ray.initCoreEnv: a later call in the same process finds no crash,
// because a crash ends the process.
//
// It answers JSON: "crash" says the previous run ended on a crash, "line"
// and "func" are that crash's short summary (crashSummary, without any
// address, host, link or path), and "kept" is false when this run's
// crash output could not be set. The trace itself stays on the phone.
func KeepCrash(dir string) (answer string) {
	var k keptCrash
	defer func() {
		if recover() != nil {
			// A crash found before the panic is still one.
			answer = fmt.Sprintf(`{"crash":%t,"kept":%t}`, k.Crash, k.Kept)
		}
	}()
	var err error
	k.Crash, err = crashOutput(dir, crashProcess)
	k.Kept = err == nil
	if k.Crash {
		k.Line, k.Func = lastCrashSummary(dir, crashProcess)
	}
	b, err := json.Marshal(k)
	if err != nil {
		return fmt.Sprintf(`{"crash":%t,"kept":%t}`, k.Crash, k.Kept)
	}
	return string(b)
}
