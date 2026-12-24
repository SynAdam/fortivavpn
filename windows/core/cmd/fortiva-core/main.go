// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Command fortiva-core is the tunnel of the Fortiva app on Windows and
// macOS: Xray-core with android/core/patches applied, its TUN inbound (a
// Wintun adapter, or a utun interface), and the control pipe or socket the
// app drives it through (internal/control).
//
//	fortiva-core service     run under the service manager; what the installer (Windows) or the app (macOS, launchd) registers
//	fortiva-core run         the same in a console, for development (as administrator on Windows, under sudo on macOS to capture)
//	fortiva-core install     register the service and start it (administrator)
//	fortiva-core stop        stop the service and wait, closing any tunnel (administrator)
//	fortiva-core uninstall   stop the service and remove it (administrator)
//	fortiva-core version     print what the core was built from
//	fortiva-core call M [P]  send method M with JSON params P to a running core and print the answer
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"syscall"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/keeper"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/service"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/tunnelend"
)

// version is set by build.sh from the app's version in pubspec.yaml.
var version = "dev"

// asService is whether this process is the service the system runs, not a
// run by hand.
var asService bool

func main() {
	cmd := "help"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	var err error
	switch cmd {
	case "service":
		asService = true
		// One check waits at a time; a check that comes while one waits
		// would close the same tunnel.
		signedOut := make(chan string, 1)
		err = service.Run(func(ctx context.Context) error {
			return serve(ctx, engine.NewLogSink(nil, false), "", signedOut)
		}, func(why string) {
			select {
			case signedOut <- why:
			default:
			}
		})
	case "run":
		err = runConsole(os.Args[2:])
	case "install":
		var exe string
		if exe, err = os.Executable(); err == nil {
			err = service.Install(exe)
		}
	case "stop":
		err = service.Stop()
	case "uninstall":
		err = service.Uninstall()
	case "version":
		out, _ := json.MarshalIndent(calls.Hello(version), "", "  ")
		fmt.Println(string(out))
	case "call":
		err = call(os.Args[2:])
	default:
		fmt.Fprintln(os.Stderr, "usage: fortiva-core service | run [-assets DIR] [-debug] | install | stop | uninstall | version | call METHOD [JSON]")
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "fortiva-core:", err)
		os.Exit(1)
	}
}

func runConsole(args []string) error {
	flags := flag.NewFlagSet("run", flag.ExitOnError)
	assets := flags.String("assets", "", "directory holding geoip.dat and geosite.dat (default: next to the executable)")
	debug := flags.Bool("debug", false, "log the core's debug messages too")
	_ = flags.Parse(args)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	return serve(ctx, engine.NewLogSink(os.Stderr, *debug), *assets, nil)
}

// serve runs the tunnel and its control endpoint until ctx ends, then closes
// the tunnel, which removes the adapter and its routes, and then the
// endpoint (servePipe). Each word on
// signedOut says the service found no one signed in to Windows
// (service.Run), which closes the tunnel too; a run by hand has none.
func serve(ctx context.Context, logs *engine.LogSink, assets string, signedOut <-chan string) error {
	// First, so a crash anywhere after it is kept: the service sends the
	// trace of a crash to a file, and "diagnostics" says core_crash, with
	// the crash's summary, for the first tunnel start after one
	// (keepCrash, calls.Options). A run by hand prints it.
	crashed, crashLine, crashFunc := false, "", ""
	if asService {
		if dir, err := serviceDir(); err != nil {
			logs.Printf("[core] the trace of a crash will not be kept: %v", err)
		} else {
			crashed, crashLine, crashFunc = keepCrash(dir, logs.Printf)
		}
	}
	if err := setAssetLocation(assets); err != nil {
		return err
	}
	// The one log handler of the process; instances are started without
	// their own (engine.LogSink).
	xlog.RegisterHandler(logs)

	// Windows and macOS capture traffic. Elsewhere the core dials through
	// its doors and nothing more, which is enough to drive it from the app
	// and the tests. On macOS capturing needs root: a run by hand without
	// it only dials.
	capture := runtime.GOOS == "windows" || (runtime.GOOS == "darwin" && os.Geteuid() == 0)

	// What a run killed with the tunnel up left in the system goes first.
	var host engine.Host
	if capture {
		host = engine.NewHost()
	}
	if host != nil {
		if err := host.Down(); err != nil {
			logs.Printf("[core] could not undo what the last run left: %v", err)
		}
	}

	var eng *engine.Engine
	binder, err := engine.NewBinder(func() {
		if eng != nil {
			logs.Printf("[engine] the network changed; measuring the doors again")
			eng.NetworkChanged()
		}
	})
	if err != nil {
		return fmt.Errorf("watch the routing table: %w", err)
	}
	// The service keeps how each tunnel ended, for the app to file at its
	// next launch when it was not running to see it (internal/tunnelend).
	// A run by hand keeps none.
	var runs engine.Runs
	var ends calls.Ends
	if asService {
		if file, err := endsFile(); err != nil {
			logs.Printf("[core] the tunnels' ends will not be kept: %v", err)
		} else {
			store := tunnelend.Open(file, version, tunnelend.BootTime(), logs.Printf)
			go store.Tick(ctx.Done())
			runs, ends = store, store
		}
	}

	// Before anything dials: the timed door checks see their own
	// connections through the engine's dialer.
	engine.InstallDoorTrace()
	eng = engine.New(engine.Options{
		Capture: capture,
		Resolve: resolve,
		Binder:  binder,
		Guard:   engine.SystemGuard(),
		Host:    host,
		Adapter: engine.PlatformAdapter,
		Logs:    logs,
		Runs:    runs,
	})

	l, err := control.Listen(control.Address)
	if err != nil {
		return fmt.Errorf("open %s: %w", control.Address, err)
	}
	logs.Printf("[core] %s (Xray %s) listening on %s", version, core.Version(), control.Address)

	// On Windows, the service an update's installer started opens the app
	// again, in the session it was closed in.
	if asService {
		relaunchAfterUpdate(logs.Printf)
	}

	// On macOS an update replaces the app under the running daemon; it ends
	// itself once no tunnel is up, and launchd starts the new core.
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	go watchReplaced(ctx, stop, eng, logs.Printf)

	// While the app is closed the service sends its heartbeats, for the
	// device the app named (internal/keeper). A run by hand sends none.
	var keep calls.Keeper
	if asService {
		k := keeper.New(keeper.Options{Engine: eng, Bind: binder.Control, Logf: logs.Printf})
		go k.Run(ctx)
		keep = k
	}

	// Windows' Shut down with Fast Startup signs everyone out and keeps
	// this process through the shutdown, tunnel and all.
	go func() {
		for {
			select {
			case <-ctx.Done():
				return
			case why := <-signedOut:
				if st := eng.Status(); st.State == engine.Connecting || st.State == engine.Connected {
					logs.Printf("[core] no one is signed in to Windows (%s); closing the tunnel", why)
					eng.SignedOut()
				}
			}
		}
	}()

	// The door checks and "reach" go around the tunnel on both systems.
	// Only Windows says so to the app: there the end-to-end test sees it
	// with the tunnel up. Nobody has seen it on a Mac with the tunnel up
	// yet (README, Not done yet).
	around := runtime.GOOS == "windows"
	srv := &control.Server{
		Handler: calls.Handler(calls.Options{Engine: eng, Logs: logs, Binder: binder, Version: version, Place: place, Update: startUpdate, Ends: ends, Keeper: keep, CoreCrash: crashed, CoreCrashLine: crashLine, CoreCrashFunc: crashFunc, ChecksAroundTunnel: around}),
		Logf:    logs.Printf,
	}
	return servePipe(ctx, srv, l, eng, ends, logs.Printf)
}

// setAssetLocation tells the core where the routing data is. A service runs
// in System32, so nothing may be left to the working directory. By default
// it is next to the executable, or, in a macOS app bundle, in the bundle's
// Resources (Contents/MacOS/fortiva-core, Contents/Resources/geoip.dat).
func setAssetLocation(dir string) error {
	if dir == "" {
		exe, err := os.Executable()
		if err != nil {
			return err
		}
		dir = filepath.Dir(exe)
		if res := filepath.Join(dir, "..", "Resources"); runtime.GOOS == "darwin" {
			if _, err := os.Stat(filepath.Join(res, "geoip.dat")); err == nil {
				dir = res
			}
		}
	}
	dir, err := filepath.Abs(dir)
	if err != nil {
		return err
	}
	for _, dat := range []string{"geoip.dat", "geosite.dat"} {
		if _, err := os.Stat(filepath.Join(dir, dat)); err != nil {
			return fmt.Errorf("no %s in %s; every routing rule needs it", dat, dir)
		}
	}
	return os.Setenv("XRAY_LOCATION_ASSET", dir)
}

func resolve(ctx context.Context, host string) ([]netip.Addr, error) {
	return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
}

func call(args []string) error {
	if len(args) == 0 {
		return errors.New("call needs a method")
	}
	var params any
	if len(args) > 1 {
		params = json.RawMessage(args[1])
	}
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	var out json.RawMessage
	if err := control.Call(ctx, control.Address, args[0], params, &out); err != nil {
		return err
	}
	if len(out) == 0 {
		out = json.RawMessage("null")
	}
	var pretty any
	if json.Unmarshal(out, &pretty) == nil {
		indented, _ := json.MarshalIndent(pretty, "", "  ")
		out = indented
	}
	fmt.Println(string(out))
	return nil
}
