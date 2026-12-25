// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Command fortiva-router is Fortiva for routers: the Windows build's tunnel
// (the same patched Xray-core and configuration), capturing on a Linux TUN
// interface everything the router forwards, and an agent that does on the
// router what the app does on a phone (internal/agent). OpenWrt runs it as
// the service /etc/init.d/fortiva; router/README.md has the package.
//
//	fortiva-router run [flags]     the service: keep the router connected
//	fortiva-router status          what it is doing, as JSON
//	fortiva-router connect         turn the tunnel on (it stays on across restarts)
//	fortiva-router disconnect      turn the tunnel off (it stays off across restarts)
//	fortiva-router location [ID]   list the locations, or go through one ("auto" for automatic)
//	fortiva-router redeem CODE     apply a Premium code to this router
//	fortiva-router gift            take the gift of the event in the last answer
//	fortiva-router version         what it was built from
//	fortiva-router call M [JSON]   send any control call and print the answer
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/xtls/xray-core/common/geodata"
	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/agent"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/geopack"
)

// version is set by router/build.sh from the app's version in pubspec.yaml.
var version = "dev"

func main() {
	cmd := "help"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	var err error
	switch cmd {
	case "run":
		err = run(os.Args[2:])
	case "status":
		err = call([]string{"agent"})
	case "connect":
		err = call([]string{"resume"})
	case "disconnect":
		err = call([]string{"pause"})
	case "redeem":
		if len(os.Args) < 3 {
			err = errors.New("redeem needs a code")
			break
		}
		params, _ := json.Marshal(map[string]string{"code": strings.TrimSpace(os.Args[2])})
		err = call([]string{"redeem", string(params)})
	case "location":
		var params string
		if params, err = locationParams(os.Args[2:]); err == nil {
			err = call([]string{"location", params})
		}
	case "gift":
		err = call([]string{"gift"})
	case "version":
		out, _ := json.MarshalIndent(hello(), "", "  ")
		fmt.Println(string(out))
	case "call":
		err = call(os.Args[2:])
	default:
		fmt.Fprintln(os.Stderr, "usage: fortiva-router run [flags] | status | connect | disconnect | location [ID|auto] | redeem CODE | gift | version | call METHOD [JSON]")
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "fortiva-router:", err)
		os.Exit(1)
	}
}

// locationParams are the params of the control call "location" for what was
// typed after the command: nothing to list the locations, "auto", or the id
// of one of them.
func locationParams(args []string) (string, error) {
	if len(args) == 0 {
		return "{}", nil
	}
	id := 0
	if want := strings.TrimSpace(args[0]); want != "auto" {
		var err error
		if id, err = strconv.Atoi(want); err != nil || id < 1 {
			return "", errors.New("location needs an id from \"fortiva location\", or auto")
		}
	}
	return fmt.Sprintf(`{"server_id":%d}`, id), nil
}

func run(args []string) error {
	flags := flag.NewFlagSet("run", flag.ExitOnError)
	state := flags.String("state", "/etc/fortiva", "directory for the device id and the saved doors (kept on flash)")
	assets := flags.String("assets", "", "directory holding geoip.dat and geosite.dat (default: next to the executable)")
	wan := flags.String("wan", "", "WAN device to bind the tunnel's own connections to (default: the device of the default route)")
	dns := flags.String("dns", config.DefaultDNS, "resolvers asked through the tunnel, comma separated IPv4 addresses")
	blockAdult := flags.Bool("block-adult", false, "block adult content: refuse the sites of the list, and ask "+config.FamilyDNS+" when -dns is the default")
	directCountry := flags.String("direct-country", "", "the country whose sites and addresses go around the tunnel, by its two-letter code (default: none)")
	model := flags.String("model", "", "the router's model, for the backend")
	osVersion := flags.String("os", "", "the firmware and its version, for the backend")
	lang := flags.String("lang", "en", "the router's interface language")
	hook := flags.String("hook", "", "program run with \"up\" when the tunnel starts carrying traffic and \"down\" when it stops, and with \"down\" at the start")
	dnsTunnel := flags.Bool("dns-tunnel", true, "run the hook with \"up\" too; off, it only takes the lookups back")
	api := flags.String("api", agent.DefaultBase, "the backend")
	capture := flags.Bool("capture", runtime.GOOS == "linux", "capture the router's traffic on a TUN interface (off: only dial the doors, for development)")
	debug := flags.Bool("debug", false, "log the core's debug lines, and write its info lines to stderr")
	_ = flags.Parse(args)

	if err := setAssetLocation(*assets); err != nil {
		return err
	}
	logs := engine.NewLogSink(os.Stderr, *debug)
	// stderr is the router's syslog. The core's Info lines name every
	// device's connections and sites, so only -debug lets them in.
	if !*debug {
		logs.QuietCore()
	}
	crashed := keepCrash(crashDir, logs.Printf)
	xlog.RegisterHandler(logs)

	resolvers := routerDNS(*dns, *blockAdult)
	country, err := directCountryOf(*directCountry)
	if err != nil {
		logs.Printf("[router] -direct-country %q is off: %v", *directCountry, err)
	}

	engine.RouterWAN = *wan
	engine.RouterAdapterName = config.RouterAdapter.Name
	engine.RouterLog = logs.Printf
	var eng *engine.Engine
	binder, err := engine.NewBinder(func() {
		if eng != nil {
			logs.Printf("[engine] the WAN changed; measuring the doors again")
			eng.NetworkChanged()
		}
	})
	if err != nil {
		return fmt.Errorf("watch the routing table: %w", err)
	}
	eng = engine.New(engine.Options{
		Capture: *capture,
		Resolve: resolver(binder),
		Binder:  binder,
		Logs:    logs,
		Adapter: engine.RouterAdapter,
	})

	store, err := agent.NewStore(*state)
	if err != nil {
		return fmt.Errorf("state directory: %w", err)
	}
	client := &agent.API{
		Base:     strings.TrimRight(*api, "/"),
		Version:  version,
		Platform: "router",
		TunnelUp: func() bool { return *capture && eng.Status().State == engine.Connected },
	}
	if b, ok := binder.(interface {
		Bind(network, address string, c syscall.RawConn) error
	}); ok {
		client.Bind = b.Bind
	}

	opts := agent.Options{
		Store:     store,
		API:       client,
		Tunnel:    eng,
		Platform:  "router",
		Version:   version,
		Model:     *model,
		OSVersion: *osVersion,
		Language:  *lang,
		DNS:       resolvers,

		BlockAdult:    *blockAdult,
		DirectCountry: country,
		Network: func() string {
			if binder == nil {
				return ""
			}
			return binder.Network()
		},
		Hook: runHook(*hook, *dnsTunnel, resolvers, logs),
		Logf: logs.Printf,

		CoreCrash: crashed,
	}
	if *capture {
		opts.Liveness = liveness
	}
	ag := agent.New(opts)

	l, err := control.Listen(control.Address)
	if err != nil {
		return fmt.Errorf("open %s: %w", control.Address, err)
	}
	logs.Printf("[router] %s (Xray %s) on %s/%s, listening on %s", version, core.Version(), runtime.GOOS, runtime.GOARCH, control.Address)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	srv := &control.Server{Handler: handler(eng, ag, logs), Logf: logs.Printf}
	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ctx, l) }()

	runErr := ag.Run(ctx)
	stop()
	eng.Close()
	if err := <-serveErr; err != nil && !errors.Is(err, net.ErrClosed) {
		logs.Printf("[router] control socket: %v", err)
	}
	return runErr
}

// handler serves the control socket. The calls the Windows app uses keep
// their names and shapes; the agent adds its own.
func handler(eng *engine.Engine, ag *agent.Agent, logs *engine.LogSink) control.Handler {
	return func(ctx context.Context, method string, params json.RawMessage) (any, error) {
		switch method {
		case "hello":
			return hello(), nil
		case "status":
			return eng.Status(), nil
		case "agent":
			return ag.Status(), nil
		case "resume":
			ag.SetPaused(false)
			return ag.Status(), nil
		case "pause":
			ag.SetPaused(true)
			return ag.Status(), nil
		case "refresh":
			ag.Refresh()
			return ag.Status(), nil
		case "location":
			return location(ctx, ag, params)
		case "redeem":
			var p struct {
				Code string `json:"code"`
			}
			if err := json.Unmarshal(params, &p); err != nil || strings.TrimSpace(p.Code) == "" {
				return nil, control.Errorf(control.CodeBadRequest, "redeem needs {\"code\": ...}")
			}
			ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
			defer cancel()
			out, err := ag.Redeem(ctx, strings.TrimSpace(p.Code))
			if err != nil {
				var apiErr *agent.APIError
				if errors.As(err, &apiErr) {
					return map[string]any{"ok": false, "status": apiErr.Status, "detail": apiErr.Body}, nil
				}
				return nil, control.Errorf(control.CodeTimeout, "%v", err)
			}
			return map[string]any{"ok": true, "result": out}, nil
		case "gift":
			// {"ok": true, "until": ...} or {"error": reason}, and the doors
			// are fetched again (agent.ClaimGift).
			ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
			defer cancel()
			return ag.ClaimGift(ctx), nil
		case "tunnelStats":
			return eng.TunnelStats(), nil
		case "logs":
			var p struct {
				Lines int `json:"lines"`
			}
			_ = json.Unmarshal(params, &p)
			if p.Lines <= 0 || p.Lines > 500 {
				p.Lines = 100
			}
			return logs.Tail(p.Lines), nil
		default:
			return nil, control.Errorf(control.CodeUnknownMethod, "%s", method)
		}
	}
}

// locationFailed is what the person reads when the backend did not send the
// doors of the location they chose. The words are the app's own
// (myServersPlaceUnavailable in lib/l10n/app_en.arb).
const locationFailed = "This location is not available right now. Try again later."

// location answers the control call of that name. Without a server_id it
// lists the places the router can go through, 0 is automatic, and any other
// one sends the router through that server.
func location(ctx context.Context, ag *agent.Agent, params json.RawMessage) (any, error) {
	var p struct {
		ServerID *int `json:"server_id"`
	}
	if len(params) > 0 {
		if err := json.Unmarshal(params, &p); err != nil || p.ServerID != nil && *p.ServerID < 0 {
			return nil, control.Errorf(control.CodeBadRequest, "location needs {\"server_id\": ...}, or 0 for automatic")
		}
	}
	answer := map[string]any{"ok": true}
	if p.ServerID != nil {
		ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
		defer cancel()
		if !ag.SetLocation(ctx, *p.ServerID) {
			answer["ok"], answer["message"] = false, locationFailed
		}
	}
	st := ag.Status()
	answer["picked"] = st.Picked
	if st.Locations == nil {
		st.Locations = []agent.Location{}
	}
	answer["locations"] = st.Locations
	return answer, nil
}

// liveness fetches the probe page the ordinary way, which on a router with a
// tunnel up goes through it.
func liveness(ctx context.Context) error {
	client := &http.Client{
		Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true},
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, config.ProbeURL, nil)
	if err != nil {
		return err
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent && resp.StatusCode != http.StatusOK {
		return fmt.Errorf("probe answered %d", resp.StatusCode)
	}
	return nil
}

// runHook runs the program at path with the event. Without up it runs only
// for "down", so a router whose lookups no longer go through the tunnel
// still removes what an earlier run left behind. The program at path is told
// the resolvers the tunnel carries lookups to in FORTIVA_DNS, so the
// network's lookups go to the same ones.
func runHook(path string, up bool, dns []string, logs *engine.LogSink) func(string) {
	if path == "" {
		return nil
	}
	return func(event string) {
		if event == "up" && !up {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, path, event)
		cmd.Env = append(os.Environ(), "FORTIVA_DNS="+strings.Join(dns, ","))
		out, err := cmd.CombinedOutput()
		if err != nil {
			logs.Printf("[router] hook %s: %v %s", event, err, strings.TrimSpace(string(out)))
		}
	}
}

// routerDNS is the resolvers of -dns, with config.FamilyDNS in place of the
// default one while adult content is blocked. Resolvers someone chose stay.
func routerDNS(dns string, blockAdult bool) []string {
	list := splitList(dns)
	if blockAdult && (len(list) == 0 || len(list) == 1 && list[0] == config.DefaultDNS) {
		return []string{config.FamilyDNS}
	}
	return list
}

// crashDir holds the program's crash files (engine.CrashOutput): memory, as
// /tmp is on OpenWrt, never the flash, because the trace of a crash can
// take megabytes. procd starts the program again after a crash, and the
// files stay until the router restarts. remove.sh deletes /tmp/fortiva.
var crashDir = filepath.Join(os.TempDir(), "fortiva")

// keepCrash sends the trace of a crash of the program to its file in dir,
// and reports whether the run before this one ended on a crash, whose
// trace it keeps as the last one.
func keepCrash(dir string, logf func(format string, args ...any)) bool {
	err := os.MkdirAll(dir, 0o755)
	crashed := false
	if err == nil {
		crashed, err = engine.CrashOutput(dir, "router")
	}
	if err != nil {
		logf("[router] the trace of a crash will not be kept: %v", err)
	}
	if crashed {
		logf("[router] the last run ended on a crash; its trace is in %s", filepath.Join(dir, engine.LastCrashFile("router")))
	}
	return crashed
}

// unpackDir is where the addresses of a country the flash's geoip.dat
// lacks are unpacked (internal/geopack): memory, as /tmp is on OpenWrt,
// never the flash. remove.sh deletes /tmp/fortiva.
var unpackDir = filepath.Join(os.TempDir(), "fortiva", "geo")

// directCountryOf unpacks the addresses of -direct-country when the flash's
// geoip.dat lacks them, points the core at the data that holds them, and
// returns the country, or "" and why it is off.
func directCountryOf(code string) (string, error) {
	dir, unpackErr := geopack.Unpack(os.Getenv("XRAY_LOCATION_ASSET"), code, unpackDir)
	if err := os.Setenv("XRAY_LOCATION_ASSET", dir); err != nil {
		return "", err
	}
	country, err := heldDirectCountry(code)
	if err != nil && unpackErr != nil {
		err = fmt.Errorf("%w (%v)", err, unpackErr)
	}
	return country, err
}

// heldDirectCountry is the country of -direct-country when the routing data
// the core reads holds every list its rules name, else "". The router ships
// every country's lists (cmd/geotrim), but the core refuses a configuration
// that names a list its files lack, so a country whose list is missing (a
// code the apps do not offer, or one that could not be unpacked) would
// stop every connect. The error says why it is "".
func heldDirectCountry(code string) (string, error) {
	if strings.TrimSpace(code) == "" {
		return "", nil
	}
	names, addresses := config.DirectLists(code)
	if addresses == nil {
		return "", errors.New("not a country code")
	}
	ips, err := geodata.ParseIPRules(addresses)
	if err == nil {
		_, err = geodata.IPReg.BuildIPMatcher(ips)
	}
	if err == nil && len(names) > 0 {
		var sites []*geodata.DomainRule
		if sites, err = geodata.ParseDomainRules(names, geodata.Domain_Substr); err == nil {
			_, err = geodata.DomainReg.BuildDomainMatcher(sites)
		}
	}
	if err != nil {
		return "", fmt.Errorf("the router's routing data does not hold its lists: %w", err)
	}
	return strings.ToLower(strings.TrimSpace(code)), nil
}

// resolver looks door names up on the WAN, around a tunnel that may be up.
func resolver(binder engine.Binder) config.Resolver {
	r := &net.Resolver{PreferGo: true}
	if b, ok := binder.(interface {
		Bind(network, address string, c syscall.RawConn) error
	}); ok {
		d := &net.Dialer{Timeout: 5 * time.Second, Control: b.Bind}
		r.Dial = d.DialContext
	}
	return func(ctx context.Context, host string) ([]netip.Addr, error) {
		return r.LookupNetIP(ctx, "ip", host)
	}
}

func splitList(s string) []string {
	var out []string
	for _, part := range strings.Split(s, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

func setAssetLocation(dir string) error {
	if dir == "" {
		exe, err := os.Executable()
		if err != nil {
			return err
		}
		dir = filepath.Dir(exe)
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

func hello() map[string]any {
	return map[string]any{
		"protocol": control.ProtocolVersion,
		"core":     version,
		"xray":     core.Version(),
		"os":       runtime.GOOS,
		"arch":     runtime.GOARCH,
		"platform": "router",
	}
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
