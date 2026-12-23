package engine

// The trace of a crash of the core's process, kept so that the next run of
// the same process can say the last one ended on a crash. The binding
// (internal/binding), the Windows and macOS service (cmd/fortiva-core) and
// the router (cmd/fortiva-router) use it. It is in the engine, which all
// three import, rather than in a package of its own, because the iOS build
// may only hold the packages ios/core/licence_hold.sh names.
//
// The Go runtime writes a crash's trace to stderr, which nothing keeps for
// an app extension, a Windows service or a launchd daemon. CrashOutput
// sends a copy to a file the next run reads.

import (
	"os"
	"path/filepath"
	"runtime/debug"
)

// CrashFile is where the Go runtime writes the trace of a crash that ends
// process, in the folder CrashOutput is given. At the next CrashOutput of
// the same process a non-empty one is renamed to LastCrashFile and
// CrashOutput reports it, so the process can say that its last run ended
// on a crash. The trace stays on the device.
//
// The name is per process because two processes may pass the same folder,
// as an app and its extension do: with one shared file, each start
// would move the trace the other process's runtime is writing to, a crash
// in the extension would land in a file nobody reads, and one in the app
// would be reported as the extension's.
func CrashFile(process string) string { return "core-crash-" + process + ".txt" }

// LastCrashFile is where CrashOutput keeps the trace of process's last
// crash.
func LastCrashFile(process string) string { return "core-crash-" + process + "-last.txt" }

// CrashOutput sends the trace of a crash of process to its CrashFile in
// dir, keeping a trace an earlier run left as its LastCrashFile. It reports
// whether there was one, also when the new file then fails. dir must exist.
func CrashOutput(dir, process string) (bool, error) {
	path := filepath.Join(dir, CrashFile(process))
	last := false
	if info, err := os.Stat(path); err == nil && info.Size() > 0 {
		if err := os.Rename(path, filepath.Join(dir, LastCrashFile(process))); err != nil {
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
