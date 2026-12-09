//go:build windows

package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/update"
)

// The app's executable, next to fortiva-core.exe (windows/installer).
const appExe = "Fortiva.exe"

// How long the service waits for the app to close before it starts the
// installer anyway, and how old a relaunch note may be.
const (
	appCloseWait = 30 * time.Second
	relaunchAge  = 15 * time.Minute
)

var updateMu sync.Mutex
var updateStarted bool

// updateDir is the folder the installer is copied to and run from: the
// "update" folder in the app's folder under Program Files, which only
// administrators and SYSTEM can write, so nobody can change the file
// between its check and its run.
func updateDir() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	return filepath.Join(filepath.Dir(exe), "update"), nil
}

type relaunchNote struct {
	Session uint32    `json:"session"`
	Version string    `json:"version"`
	At      time.Time `json:"at"`
}

// startUpdate answers the app's "update" call: install the update the app
// downloaded, without asking anyone, and open the app again after.
//
// params: {"manifest": the .sig file's JSON, "path": the downloaded
// installer, "pid": the app's process id}. The service trusts none of it:
// the manifest must be signed with a pinned key (update.Verify), be for
// Windows and newer than this service, and the installer is copied into
// updateDir and checked there (update.CopyChecked) before it runs. The
// answer comes before the installer starts: the app closes then, the
// service waits for it to (pid), and starts the installer silently. The
// installer stops this service, replaces the files, and starts the new
// one, which opens the app again in the same Windows session
// (relaunchAfterUpdate).
func startUpdate(params json.RawMessage) (any, error) {
	var p struct {
		Manifest json.RawMessage `json:"manifest"`
		Path     string          `json:"path"`
		PID      uint32          `json:"pid"`
	}
	if err := calls.Decode(params, &p); err != nil {
		return nil, err
	}
	refuse := func(format string, args ...any) (any, error) {
		return nil, control.Errorf(control.CodeUpdateRefused, format, args...)
	}
	m, err := update.Parse(p.Manifest)
	if err != nil {
		return refuse("%v", err)
	}
	if m.Platform != update.Windows {
		return refuse("the update is for %s", m.Platform)
	}
	if err := update.Verify(m, update.PinnedKeys()); err != nil {
		return refuse("%v", err)
	}
	if newer, err := update.Newer(m.Version, version); err != nil || !newer {
		return refuse("%s is not newer than this service's %s", m.Version, version)
	}
	if p.Path == "" {
		return refuse("no file")
	}

	updateMu.Lock()
	defer updateMu.Unlock()
	if updateStarted {
		return refuse("an update is already starting")
	}
	dir, err := updateDir()
	if err != nil {
		return refuse("%v", err)
	}
	// What an earlier update left. A file the last installer still holds
	// stays; it is not run.
	_ = os.RemoveAll(dir)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return refuse("%v", err)
	}
	installer := filepath.Join(dir, m.File)
	if err := update.CopyChecked(p.Path, installer, m); err != nil {
		return refuse("%v", err)
	}

	note, _ := json.Marshal(relaunchNote{Session: sessionOf(p.PID), Version: m.Version, At: time.Now()})
	if err := os.WriteFile(filepath.Join(dir, "relaunch.json"), note, 0o600); err != nil {
		return refuse("%v", err)
	}
	updateStarted = true
	go func() {
		waitForExit(p.PID, appCloseWait)
		if err := runInstaller(installer, dir); err != nil {
			fmt.Fprintln(os.Stderr, "fortiva-core: could not start the update:", err)
			updateMu.Lock()
			updateStarted = false
			updateMu.Unlock()
		}
	}()
	return map[string]any{"version": m.Version}, nil
}

// sessionOf is the Windows session of process pid, where the app is opened
// again: the console's session when pid says nothing.
func sessionOf(pid uint32) uint32 {
	var session uint32
	if pid != 0 && windows.ProcessIdToSessionId(pid, &session) == nil {
		return session
	}
	return windows.WTSGetActiveConsoleSessionId()
}

// waitForExit waits for process pid to end, for at most limit.
func waitForExit(pid uint32, limit time.Duration) {
	if pid == 0 {
		return
	}
	h, err := windows.OpenProcess(windows.SYNCHRONIZE, false, pid)
	if err != nil {
		return
	}
	defer windows.CloseHandle(h)
	_, _ = windows.WaitForSingleObject(h, uint32(limit.Milliseconds()))
}

// runInstaller starts the installer silently and lets it go: it outlives
// this service, which it stops. Its log is in dir.
func runInstaller(installer, dir string) error {
	start := func(flags uint32) error {
		cmd := exec.Command(installer,
			"/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-",
			"/LOG="+filepath.Join(dir, "setup.log"))
		cmd.Dir = dir
		cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: flags}
		if err := cmd.Start(); err != nil {
			return err
		}
		return cmd.Process.Release()
	}
	const flags = windows.CREATE_NEW_PROCESS_GROUP | windows.DETACHED_PROCESS
	// Out of the service's job, if it has one that allows it, so the
	// installer is not ended with the service.
	if err := start(flags | windows.CREATE_BREAKAWAY_FROM_JOB); err == nil {
		return nil
	}
	return start(flags)
}

// relaunchAfterUpdate opens the app again after an update the app asked
// for (startUpdate), in the Windows session it was closed in. The service
// that runs it is the one the installer started; it does this once, right
// after it starts, and only for a note under relaunchAge old.
func relaunchAfterUpdate(logf func(string, ...any)) {
	dir, err := updateDir()
	if err != nil {
		return
	}
	path := filepath.Join(dir, "relaunch.json")
	data, err := os.ReadFile(path)
	if err != nil {
		return
	}
	_ = os.Remove(path)
	var note relaunchNote
	if err := json.Unmarshal(data, &note); err != nil || time.Since(note.At) > relaunchAge {
		return
	}
	if note.Version != version {
		logf("[update] the update to %s did not install; this is %s", note.Version, version)
	} else {
		logf("[update] updated to %s", version)
	}
	exe, err := os.Executable()
	if err != nil {
		return
	}
	app := filepath.Join(filepath.Dir(exe), appExe)
	if err := startInSession(note.Session, app); err != nil {
		logf("[update] could not open the app again: %v", err)
	}
}

// startInSession starts program as the user signed in to session, on that
// session's desktop.
func startInSession(session uint32, program string) error {
	var token windows.Token
	if err := windows.WTSQueryUserToken(session, &token); err != nil {
		return fmt.Errorf("the session's user: %w", err)
	}
	defer token.Close()
	var env *uint16
	if err := windows.CreateEnvironmentBlock(&env, token, false); err != nil {
		return fmt.Errorf("the user's environment: %w", err)
	}
	defer windows.DestroyEnvironmentBlock(env)

	name, err := windows.UTF16PtrFromString(program)
	if err != nil {
		return err
	}
	line, err := windows.UTF16PtrFromString(windows.EscapeArg(program))
	if err != nil {
		return err
	}
	cwd, err := windows.UTF16PtrFromString(filepath.Dir(program))
	if err != nil {
		return err
	}
	desktop, err := windows.UTF16PtrFromString(`winsta0\default`)
	if err != nil {
		return err
	}
	si := windows.StartupInfo{Desktop: desktop}
	si.Cb = uint32(unsafe.Sizeof(si))
	var pi windows.ProcessInformation
	if err := windows.CreateProcessAsUser(token, name, line, nil, nil, false,
		windows.CREATE_UNICODE_ENVIRONMENT|windows.CREATE_NEW_PROCESS_GROUP,
		env, cwd, &si, &pi); err != nil {
		return err
	}
	windows.CloseHandle(pi.Thread)
	windows.CloseHandle(pi.Process)
	return nil
}
