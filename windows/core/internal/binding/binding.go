// Package binding is what the iOS binding does. windows/core/apple exports
// it as C functions in FortivaCore.framework (ios/core/build.sh); this
// package holds the work, so it is tested on any platform.
//
// The binding keeps one engine for the process. The packet tunnel
// extension runs the tunnel with it, and the app checks doors with it.
// Each process calls Init first, and again whenever it wants a clean
// start: iOS may start the extension's next tunnel in the same process.
//
// Every function takes and returns JSON. The answer is the desktop pipe's:
// {"ok":true,"result":...} or {"ok":false,"error":{"code":...,"message":...}}
// (internal/control). A request to Call is the pipe's too:
// {"v":1,"method":...,"params":{...}}.
package binding

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"regexp"
	"runtime/debug"
	"sync"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/nat64"
)

// InitParams is what Init takes.
type InitParams struct {
	// Process names the process that calls Init: "extension" for the
	// packet tunnel extension, "app" for the app. Its crash files carry
	// the name (CrashFile), so two processes that share StateDir do not
	// take each other's traces. A lowercase word of up to 32 letters,
	// digits and hyphens.
	Process string `json:"process"`
	// StateDir is a folder the binding may write to, such as the app
	// group's container. It holds the process's crash files.
	StateDir string `json:"stateDir"`
	// AssetDir holds geoip.dat and geosite.dat, which the routing rules of
	// every tunnel need. Door checks do not need them. Empty leaves the
	// folder unset, and a tunnel then fails to start.
	AssetDir string `json:"assetDir,omitempty"`
	// MemoryLimitMiB is the Go runtime's soft memory limit
	// (debug.SetMemoryLimit). iOS ends a packet tunnel extension that uses
	// more than 50 MiB, and the extension passes 30, as upstream libXray
	// does on iOS. The limit makes the collector run more often as the heap
	// nears it; it cannot shrink memory the network stack holds. 0 leaves
	// the limit as it is, which in a new process is Go's default, no
	// limit: right for the app.
	MemoryLimitMiB int `json:"memoryLimitMiB,omitempty"`
	// GCPercent is debug.SetGCPercent's value. The extension passes a low
	// one, such as 10. 0 leaves it as it is.
	GCPercent int `json:"gcPercent,omitempty"`
	// Debug keeps the core's debug lines in the log ring too.
	Debug bool `json:"debug,omitempty"`
	// Version is the app's version, for hello and diagnostics.
	Version string `json:"version,omitempty"`
}

// CrashFile is where the Go runtime writes the trace of a crash that ends
// process, in StateDir. At the next Init of the same process a non-empty
// one is renamed to LastCrashFile and Init answers "lastCrash": true, so
// the app can report that the extension ended on a crash. The trace stays
// on the phone.
//
// The name is per process because the app and the extension may pass the
// same folder: with one shared file, each Init would move the trace the
// other process's runtime is writing to, a crash in the extension would
// land in a file nobody reads, and one in the app would be reported as
// the extension's.
func CrashFile(process string) string { return "core-crash-" + process + ".txt" }

// LastCrashFile is where Init keeps the trace of process's last crash.
func LastCrashFile(process string) string { return "core-crash-" + process + "-last.txt" }

// processName is what InitParams.Process may be: a word, never a path.
var processName = regexp.MustCompile(`^[a-z][a-z0-9-]{0,31}$`)

// verifyURLs replaces the engine's probe URLs when set. Only tests set it.
var verifyURLs []string

// callTimeout bounds one call. The longest is prepare: 8 seconds of
// lookups, then a fetch through the doors.
const callTimeout = 60 * time.Second

var state struct {
	sync.Mutex
	eng     *engine.Engine
	handler control.Handler
	// ipv4 is whether the phone's network has IPv4, as setNat64 last said.
	// Without it, door names are looked up to their IPv6 addresses.
	ipv4 bool
}

// Init starts the binding afresh. It stops any tunnel an earlier Init left
// in this process and clears what the core keeps for the whole process,
// then applies p. The answer's result is {core, xray, assets, lastCrash}.
func Init(raw []byte) (out []byte) {
	defer recoverInto(&out, "init")
	var p InitParams
	if err := strictJSON(raw, &p); err != nil {
		return answer(nil, control.Errorf(control.CodeBadRequest, "init: %v", err))
	}
	result, err := initWith(p)
	return answer(result, err)
}

func initWith(p InitParams) (map[string]any, error) {
	// Every input is checked before anything changes: a refused Init
	// leaves the running engine, the process's settings and the crash
	// files as they were, so the next Init still reports a crash.
	if !processName.MatchString(p.Process) {
		return nil, control.Errorf(control.CodeBadRequest, `init: process must name the process, such as "extension" or "app"`)
	}
	if p.StateDir == "" {
		return nil, control.Errorf(control.CodeBadRequest, "init: no stateDir")
	}
	if p.AssetDir != "" {
		for _, dat := range []string{"geoip.dat", "geosite.dat"} {
			if _, err := os.Stat(filepath.Join(p.AssetDir, dat)); err != nil {
				return nil, control.Errorf(control.CodeBadRequest, "init: no %s in assetDir", dat)
			}
		}
	}
	if err := os.MkdirAll(p.StateDir, 0o700); err != nil {
		return nil, control.Errorf(control.CodeBadRequest, "init: state folder: %v", err)
	}

	state.Lock()
	defer state.Unlock()

	// A reused process starts clean.
	if state.eng != nil {
		state.eng.Disconnect()
	}
	state.eng, state.handler = nil, nil
	engine.ResetProcess()
	state.ipv4 = true
	// Once, before anything in this process dials: bindChecks and
	// setNat64 then only change what the hooks read
	// (engine.InstallCheckBinding, engine.InstallNAT64), and the timed
	// door checks see their own connections (engine.InstallDoorTrace,
	// the same dialer as the NAT64 one).
	engine.InstallCheckBinding()
	engine.InstallNAT64()
	engine.InstallDoorTrace()

	if p.MemoryLimitMiB > 0 {
		debug.SetMemoryLimit(int64(p.MemoryLimitMiB) << 20)
	}
	if p.GCPercent > 0 {
		debug.SetGCPercent(p.GCPercent)
	}
	lastCrash, err := crashOutput(p.StateDir, p.Process)
	if err != nil {
		return nil, control.Errorf(control.CodeInternal, "init: crash file: %v", err)
	}

	assets := false
	if p.AssetDir != "" {
		if err := os.Setenv("XRAY_LOCATION_ASSET", p.AssetDir); err != nil {
			return nil, err
		}
		assets = true
	} else {
		_ = os.Unsetenv("XRAY_LOCATION_ASSET")
	}

	// The one log handler of the process (engine.LogSink). Nothing is
	// written to a file: diagnostics read the ring.
	logs := engine.NewLogSink(nil, p.Debug)
	xlog.RegisterHandler(logs)
	eng := engine.New(engine.Options{
		Capture:    true,
		Resolve:    resolve,
		Logs:       logs,
		Adapter:    func() config.AdapterSpec { return config.IOSAdapter },
		VerifyURLs: verifyURLs,
		PingURL:    first(verifyURLs),
	})
	state.eng = eng
	state.handler = calls.Handler(calls.Options{Engine: eng, Logs: logs, Version: p.Version, IOS: true})
	logs.Printf("[binding] ready in the %s (memory limit %d MiB, gc %d%%)", p.Process, p.MemoryLimitMiB, p.GCPercent)

	return map[string]any{
		"core":      p.Version,
		"xray":      core.Version(),
		"assets":    assets,
		"lastCrash": lastCrash,
	}, nil
}

// crashOutput sends the trace of a crash of process to its CrashFile in
// dir, keeping a trace an earlier run left as its LastCrashFile. It
// reports whether there was one.
func crashOutput(dir, process string) (bool, error) {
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

// Call answers one request in the desktop pipe's framing. Besides the
// calls of internal/calls (with its IOS set) it has setNat64, bindChecks,
// reach and memory.
func Call(raw []byte) (out []byte) {
	var req control.Request
	defer recoverInto(&out, "call")
	if err := json.Unmarshal(raw, &req); err != nil || req.Method == "" {
		if err == nil {
			err = errors.New("no method")
		}
		return answer(nil, control.Errorf(control.CodeBadRequest, "%v", err))
	}
	if req.V != control.ProtocolVersion {
		return answer(nil, control.Errorf(control.CodeVersion, "the app speaks protocol %d, the core speaks %d", req.V, control.ProtocolVersion))
	}
	state.Lock()
	h := state.handler
	state.Unlock()
	if h == nil {
		return answer(nil, control.Errorf(control.CodeBadRequest, "call FortivaInit first"))
	}
	switch req.Method {
	case "setNat64":
		return answer(setNat64(req.Params))
	case "bindChecks":
		return answer(bindChecks(req.Params))
	case "reach":
		return answer(reach(req.Params))
	case "memory":
		return answer(Memory(), nil)
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	return answer(h(ctx, req.Method, req.Params))
}

// AttachTun finishes a start that the call "prepare" began, on fd, the
// utun descriptor of the extension (engine.Engine.Attach). The result is
// the tunnel's status.
func AttachTun(fd int) (out []byte) {
	defer recoverInto(&out, "attach")
	state.Lock()
	eng := state.eng
	state.Unlock()
	if eng == nil {
		return answer(nil, control.Errorf(control.CodeBadRequest, "call FortivaInit first"))
	}
	return answer(eng.Attach(fd))
}

// setNat64 is what the phone's network can reach, from the system's path
// (NWPath): {"prefixes": [...], "ipv4": bool}. prefixes are the network's
// NAT64 prefixes (nw_nat64_copy_prefixes), the first valid one is used,
// and only while ipv4 is false. ipv4 is required, because guessing it
// wrong either breaks every IPv4 door or sends IPv6 where none goes. The
// result is {"nat64": bool}, whether IPv4 addresses are now translated.
func setNat64(params json.RawMessage) (any, error) {
	var p struct {
		Prefixes []string `json:"prefixes"`
		IPv4     *bool    `json:"ipv4"`
	}
	if err := calls.Decode(params, &p); err != nil {
		return nil, err
	}
	if p.IPv4 == nil {
		return nil, control.Errorf(control.CodeBadRequest, "setNat64 needs ipv4")
	}
	var prefix netip.Prefix
	if !*p.IPv4 {
		var bad error
		for _, s := range p.Prefixes {
			candidate, err := netip.ParsePrefix(s)
			if err == nil {
				err = nat64.Valid(candidate)
			}
			if err != nil {
				bad = err
				continue
			}
			prefix = candidate
			break
		}
		if !prefix.IsValid() && bad != nil {
			return nil, control.Errorf(control.CodeBadRequest, "setNat64: %v", bad)
		}
	}
	if err := engine.SetNAT64(prefix); err != nil {
		return nil, control.Errorf(control.CodeBadRequest, "setNat64: %v", err)
	}
	state.Lock()
	state.ipv4 = *p.IPv4
	state.Unlock()
	return map[string]any{"nat64": prefix.IsValid()}, nil
}

// resolve looks a door's name up before the tunnel starts. On a network
// without IPv4 it keeps only the IPv6 answers, which on a NAT64 network
// include the DNS64 resolver's synthesized ones, so the door is dialled
// at an address the network can reach. The config builder prefers IPv4
// otherwise.
func resolve(ctx context.Context, host string) ([]netip.Addr, error) {
	addrs, err := net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	if err != nil {
		return nil, err
	}
	state.Lock()
	ipv4 := state.ipv4
	state.Unlock()
	return PreferFamily(addrs, ipv4), nil
}

// PreferFamily drops the IPv4 answers when the network has no IPv4 and
// there is an IPv6 one to dial instead. cmd/doorsweep looks door names up
// with it too, so that its -nat64 run dials what the extension dials.
func PreferFamily(addrs []netip.Addr, ipv4 bool) []netip.Addr {
	if ipv4 {
		return addrs
	}
	var six []netip.Addr
	for _, a := range addrs {
		if a.Unmap().Is6() {
			six = append(six, a)
		}
	}
	if len(six) == 0 {
		return addrs
	}
	return six
}

// answer encodes a result or an error as the pipe does. Any error that is
// not a *control.Error is reported as CodeInternal.
func answer(result any, err error) []byte {
	resp := control.Response{OK: err == nil, Result: result}
	if err != nil {
		var coded *control.Error
		if !errors.As(err, &coded) {
			coded = &control.Error{Code: control.CodeInternal, Message: err.Error()}
		}
		resp.Result, resp.Error = nil, coded
	}
	out, merr := json.Marshal(resp)
	if merr != nil {
		out, _ = json.Marshal(control.Response{Error: control.Errorf(control.CodeInternal, "unencodable result: %v", merr)})
	}
	return out
}

// recoverInto turns a panic in an exported function into an error answer,
// so a bug in one call does not end the extension. Panics in other
// goroutines still end the process; CrashFile then holds the trace.
func recoverInto(out *[]byte, where string) {
	if r := recover(); r != nil {
		*out = answer(nil, control.Errorf(control.CodeInternal, "panic in %s: %v", where, r))
	}
}

// strictJSON decodes raw into v, refusing fields v does not have.
func strictJSON(raw []byte, v any) error {
	if len(raw) == 0 {
		return errors.New("no parameters")
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	return dec.Decode(v)
}

func first(list []string) string {
	if len(list) == 0 {
		return ""
	}
	return list[0]
}
