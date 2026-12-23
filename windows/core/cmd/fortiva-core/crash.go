package main

import (
	"os"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// crashProcess names the service's crash files (engine.CrashFile).
const crashProcess = "service"

// keepCrash sends the trace of a crash of the service to its file in dir,
// where the system keeps nothing the service writes to stderr. It reports
// whether the run before this one ended on a crash, whose trace it keeps
// as the last one (engine.CrashOutput), and that trace's short summary
// (engine.CrashSummary). The summary never goes in the log, whose tail
// the app sends whatever the backend's crash_summary switch says.
func keepCrash(dir string, logf func(format string, args ...any)) (crashed bool, line, fn string) {
	err := os.MkdirAll(dir, 0o755)
	if err == nil {
		crashed, err = engine.CrashOutput(dir, crashProcess)
	}
	if err != nil {
		logf("[core] the trace of a crash will not be kept: %v", err)
	}
	if crashed {
		logf("[core] the last run ended on a crash; its trace is in %s", engine.LastCrashFile(crashProcess))
		line, fn = engine.LastCrashSummary(dir, crashProcess)
	}
	return crashed, line, fn
}
