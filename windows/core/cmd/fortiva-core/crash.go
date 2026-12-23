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
// as the last one (engine.CrashOutput).
func keepCrash(dir string, logf func(format string, args ...any)) bool {
	err := os.MkdirAll(dir, 0o755)
	crashed := false
	if err == nil {
		crashed, err = engine.CrashOutput(dir, crashProcess)
	}
	if err != nil {
		logf("[core] the trace of a crash will not be kept: %v", err)
	}
	if crashed {
		logf("[core] the last run ended on a crash; its trace is in %s", engine.LastCrashFile(crashProcess))
	}
	return crashed
}
