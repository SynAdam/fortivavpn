// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Command fortiva-terminal is Fortiva for the programs a person runs in a
// terminal, on Linux and macOS: the router build's tunnel and agent
// (internal/agent), without a TUN interface, and a proxy port on the
// loopback address (internal/localproxy) that takes SOCKS5 and HTTP. The
// port needs a password made new each run, so other people's programs on
// the same computer cannot use it. Nothing else on the computer changes,
// and it needs no root. terminal/README.md has the files and how to use
// them.
//
//	fortiva-terminal run [flags]     keep the tunnel up and serve the proxy port
//	fortiva-terminal env             the shell lines that send programs through the port
//	fortiva-terminal status          what it is doing, as JSON
//	fortiva-terminal connect         turn the tunnel on (it stays on across restarts)
//	fortiva-terminal disconnect      turn the tunnel off (it stays off across restarts)
//	fortiva-terminal location [ID]   list the locations, or go through one ("auto" for automatic)
//	fortiva-terminal redeem CODE     apply a Premium code to this computer
//	fortiva-terminal gift            take the gift of the event in the last answer
//	fortiva-terminal version         what it was built from
//	fortiva-terminal call M [JSON]   send any control call and print the answer
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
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
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/localproxy"
)

// version is set by terminal/build.sh from the app's version in pubspec.yaml.
var version = "dev"

// platform is what the program registers as, and what the backend's preview
// switch decides on.
const platform = "terminal"

// DefaultListen is the proxy port's address: the port v2rayN and other
// desktop clients use, so a program set up for one of them finds it.
const DefaultListen = "127.0.0.1:10808"

// The environment: DirEnv moves the state directory for every command,
// CodeEnv gives the preview code in place of -code.
const (
	DirEnv  = "FORTIVA_TERMINAL_DIR"
	CodeEnv = "FORTIVA_PREVIEW_CODE"
)

// The website's pages run names before it registers, in English as the
// program is: the Terms the apps' first run asks a person to agree to, and
// the privacy policy.
const (
	termsPage   = "https://fortivavpn.com/terms"
	privacyPage = "https://fortivavpn.com/privacy"
)

// Files in the state directory: the control socket and the preview code.
const (
	socketName = "control.sock"
	codeName   = "preview-code"
)

const usage = "usage: fortiva-terminal run [flags] | env | status | connect | disconnect | location [ID|auto] | redeem CODE | gift | version | call METHOD [JSON]"

func main() {
	cmd := "help"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	var err error
	switch cmd {
	case "run":
		err = run(os.Args[2:])
	case "env":
		err = printEnv(os.Stdout)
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
	case "help", "-h", "-help", "--help":
		fmt.Println(usage)
	default:
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "fortiva-terminal:", err)
		os.Exit(1)
	}
}

// stateDir holds the device id, the saved doors, the preview code and the
// control socket: DirEnv, or fortiva-terminal in the user's configuration
// directory (~/.config on Linux, ~/Library/Application Support on macOS).
func stateDir() (string, error) {
	if dir := strings.TrimSpace(os.Getenv(DirEnv)); dir != "" {
		return filepath.Abs(dir)
	}
	base, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(base, "fortiva-terminal"), nil
}

func socketPath() (string, error) {
	dir, err := stateDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, socketName), nil
}

// errNoCode is what a run without a preview code says.
var errNoCode = errors.New("this preview needs the code the team gave you: fortiva-terminal run -code CODE")

// previewCode is the code of -code or CodeEnv, which is then kept in dir
// for the runs after this one, or else the code kept there.
func previewCode(dir, given string) (string, error) {
	if given = strings.TrimSpace(given); given == "" {
		given = strings.TrimSpace(os.Getenv(CodeEnv))
	}
	file := filepath.Join(dir, codeName)
	if given != "" {
		if err := os.WriteFile(file, []byte(given+"\n"), 0o600); err != nil {
			return "", fmt.Errorf("keep the preview code: %w", err)
		}
		return given, nil
	}
	saved, err := os.ReadFile(file)
	if err != nil {
		return "", errNoCode
	}
	if code := strings.TrimSpace(string(saved)); code != "" {
		return code, nil
	}
	return "", errNoCode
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
			return "", errors.New("location needs an id from \"fortiva-terminal location\", or auto")
		}
	}
	return fmt.Sprintf(`{"server_id":%d}`, id), nil
}

// proxyPort is the port of this run, for "env" and "status".
type proxyPort struct {
	Address  string `json:"address"`
	User     string `json:"user"`
	Password string `json:"password"`
}

func run(args []string) error {
	flags := flag.NewFlagSet("run", flag.ExitOnError)
	listen := flags.String("listen", DefaultListen, "the proxy port's address; only a loopback address is taken")
	code := flags.String("code", "", "the preview code the team gave you, kept for the next runs (or "+CodeEnv+")")
	assets := flags.String("assets", "", "directory holding geoip.dat and geosite.dat (default: next to the program)")
	dns := flags.String("dns", config.DefaultDNS, "resolvers asked through the tunnel, comma separated IPv4 addresses")
	blockAdult := flags.Bool("block-adult", false, "block adult content: refuse the sites of the list, and ask "+config.FamilyDNS+" when -dns is the default")
	directCountry := flags.String("direct-country", "", "the country whose sites and addresses go around the tunnel, by its two-letter code (default: none)")
	lang := flags.String("lang", "en", "your language, by its two-letter code")
	api := flags.String("api", agent.DefaultBase, "the backend")
	debug := flags.Bool("debug", false, "log the core's debug lines, and write its info lines to stderr")
	_ = flags.Parse(args)

	if err := localproxy.Loopback(*listen); err != nil {
		return err
	}
	dir, err := stateDir()
	if err != nil {
		return err
	}
	store, err := agent.NewStore(dir)
	if err != nil {
		return fmt.Errorf("state directory: %w", err)
	}
	preview, err := previewCode(dir, *code)
	if err != nil {
		return err
	}
	sock := filepath.Join(dir, socketName)
	if answers(sock) {
		return errors.New("fortiva-terminal is already running; \"fortiva-terminal status\" says what it is doing")
	}
	if err := setAssetLocation(*assets); err != nil {
		return err
	}

	logs := engine.NewLogSink(os.Stderr, *debug)
	// The core's Info lines name every site a program reaches, so only
	// -debug lets them in.
	if !*debug {
		logs.QuietCore()
	}
	crashed := keepCrash(cacheDir(), logs.Printf)
	xlog.RegisterHandler(logs)

	resolvers := terminalDNS(*dns, *blockAdult)
	country, err := directCountryOf(*directCountry)
	if err != nil {
		logs.Printf("[terminal] -direct-country %q is off: %v", *directCountry, err)
	}

	// No TUN interface: the tunnel only dials, for the proxy port and the
	// agent's calls.
	eng := engine.New(engine.Options{
		Resolve: func(ctx context.Context, host string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		},
		Logs: logs,
	})
	client := &agent.API{
		Base:       strings.TrimRight(*api, "/"),
		Version:    version,
		Platform:   platform,
		TunnelUp:   func() bool { return eng.Status().State == engine.Connected },
		TunnelDial: eng.Dial,
		Header:     http.Header{agent.PreviewHeader: {preview}},
	}
	ag := agent.New(agent.Options{
		Store:    store,
		API:      client,
		Tunnel:   eng,
		Platform: platform,
		Version:  version,
		// No model: a computer's model says nothing the backend needs.
		OSVersion: runtime.GOOS + "/" + runtime.GOARCH,
		Language:  *lang,
		DNS:       resolvers,

		BlockAdult:    *blockAdult,
		DirectCountry: country,
		Liveness:      liveness(eng, config.ProbeURL),
		Logf:          logs.Printf,

		CoreCrash: crashed,
	})

	password, err := localproxy.NewPassword()
	if err != nil {
		return err
	}
	pl, err := net.Listen("tcp", *listen)
	if err != nil {
		return fmt.Errorf("the proxy port: %w", err)
	}
	port := proxyPort{Address: pl.Addr().String(), User: localproxy.DefaultUser, Password: password}
	proxy := &localproxy.Server{Dial: dialThrough(eng), User: port.User, Password: port.Password, Logf: logs.Printf}

	cl, err := control.Listen(sock)
	if err != nil {
		_ = pl.Close()
		return fmt.Errorf("open %s: %w", sock, err)
	}
	defer os.Remove(sock)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	var serving sync.WaitGroup
	srv := &control.Server{Handler: handler(eng, ag, logs, port), Logf: logs.Printf}
	serving.Add(2)
	go func() {
		defer serving.Done()
		if err := srv.Serve(ctx, cl); err != nil && !errors.Is(err, net.ErrClosed) {
			logs.Printf("[terminal] control socket: %v", err)
		}
	}()
	go func() {
		defer serving.Done()
		if err := proxy.Serve(ctx, pl); err != nil {
			logs.Printf("[terminal] proxy port: %v", err)
		}
	}()

	logs.Printf("[terminal] %s (Xray %s) on %s/%s", version, core.Version(), runtime.GOOS, runtime.GOARCH)
	exe, err := os.Executable()
	if err != nil {
		exe = "fortiva-terminal"
	}
	// A folder DirEnv gave goes in the env line, because a new terminal
	// does not have the variable and env would look in the default folder.
	lineDir := ""
	if strings.TrimSpace(os.Getenv(DirEnv)) != "" {
		lineDir = dir
	}
	fmt.Fprint(os.Stderr, banner(port.Address, exe, lineDir))

	runErr := ag.Run(ctx)
	stop()
	eng.Close()
	serving.Wait()
	return runErr
}

// banner is what run prints once the port is open, before the program
// registers or sends anything: the Terms line the apps show before first
// use, the privacy policy, and the port. The env line names the program by
// its full path, because the folder it was unpacked in is usually not on
// PATH and a new terminal starts in another folder. When dir is not empty,
// run was started with DirEnv, and the line gives env that state folder,
// whose socket says the port.
func banner(address, exe, dir string) string {
	command := shellWord(exe) + " env"
	if dir != "" {
		command = DirEnv + "=" + shellWord(dir) + " " + command
	}
	return "By continuing you agree to the Terms: " + termsPage + "\n" +
		"What it sends and keeps: " + privacyPage + "\n\n" +
		"fortiva-terminal: the proxy port is " + address + " (SOCKS5 and HTTP).\n" +
		"In each terminal you want to use it from, run:\n\n" +
		"    eval \"$(" + command + ")\"\n\n"
}

// shellWord quotes s for a POSIX shell when it holds anything but letters,
// digits and the marks a path usually has.
func shellWord(s string) string {
	safe := s != ""
	for _, r := range s {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || strings.ContainsRune("/._-+:@%,=", r)) {
			safe = false
			break
		}
	}
	if safe {
		return s
	}
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

// dialThrough is the proxy port's dialer: the tunnel, with "no tunnel"
// answered as the port says it.
func dialThrough(eng *engine.Engine) func(ctx context.Context, network, addr string) (net.Conn, error) {
	return func(ctx context.Context, network, addr string) (net.Conn, error) {
		c, err := eng.Dial(ctx, network, addr)
		if errors.Is(err, engine.ErrNotConnected) {
			return nil, localproxy.ErrNoTunnel
		}
		return c, err
	}
}

// liveness fetches the probe page at probe through the tunnel, as the
// router fetches it through its TUN interface: three failures in a row
// replace the tunnel (agent.Options.Liveness).
func liveness(eng *engine.Engine, probe string) func(ctx context.Context) error {
	client := &http.Client{
		Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true, DialContext: eng.Dial},
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	return func(ctx context.Context) error {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, probe, nil)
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
}

// handler serves the control socket: the router's calls, and "proxy", the
// port of this run with its password. The socket is the user's own (0600,
// in a 0700 directory), so only the user can ask.
func handler(eng *engine.Engine, ag *agent.Agent, logs *engine.LogSink, port proxyPort) control.Handler {
	return func(ctx context.Context, method string, params json.RawMessage) (any, error) {
		switch method {
		case "hello":
			return hello(), nil
		case "status":
			return eng.Status(), nil
		case "agent":
			return withPort(ag.Status(), port), nil
		case "resume":
			ag.SetPaused(false)
			return withPort(ag.Status(), port), nil
		case "pause":
			ag.SetPaused(true)
			return withPort(ag.Status(), port), nil
		case "refresh":
			ag.Refresh()
			return withPort(ag.Status(), port), nil
		case "proxy":
			return port, nil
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
			// are fetched again (agent.ClaimGift), as on the router.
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

// status is the agent's status with the proxy port's address, without its
// password.
type status struct {
	agent.Status
	Proxy string `json:"proxy"`
}

func withPort(st agent.Status, port proxyPort) status {
	return status{Status: st, Proxy: port.Address}
}

// locationFailed is what the person reads when the backend did not send the
// doors of the location they chose. The words are the app's own
// (myServersPlaceUnavailable in lib/l10n/app_en.arb).
const locationFailed = "This location is not available right now. Try again later."

// location answers the control call of that name, as the router's does.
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

// printEnv writes the shell lines that send programs through the port of
// the running program: the HTTP proxy for the tools that read http_proxy
// and https_proxy, SOCKS5 with lookups at the far end for the ones that
// read ALL_PROXY, and nothing through it for this computer itself.
func printEnv(w io.Writer) error {
	sock, err := socketPath()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	var port proxyPort
	if err := control.Call(ctx, sock, "proxy", nil, &port); err != nil {
		return fmt.Errorf("fortiva-terminal is not running (start it with \"fortiva-terminal run\"): %w", err)
	}
	_, err = io.WriteString(w, envLines(port))
	return err
}

func envLines(port proxyPort) string {
	user := url.UserPassword(port.User, port.Password)
	httpURL := (&url.URL{Scheme: "http", User: user, Host: port.Address}).String()
	socksURL := (&url.URL{Scheme: "socks5h", User: user, Host: port.Address}).String()
	var b strings.Builder
	set := func(name, value string) {
		fmt.Fprintf(&b, "export %s='%s'\n", name, value)
	}
	for _, name := range []string{"http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY"} {
		set(name, httpURL)
	}
	for _, name := range []string{"all_proxy", "ALL_PROXY"} {
		set(name, socksURL)
	}
	for _, name := range []string{"no_proxy", "NO_PROXY"} {
		set(name, "localhost,127.0.0.1,::1")
	}
	return b.String()
}

// answers says whether a run already serves the socket at path.
func answers(path string) bool {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	return control.Call(ctx, path, "hello", nil, nil) == nil
}

// terminalDNS is the resolvers of -dns, with config.FamilyDNS in place of
// the default one while adult content is blocked, as the router's are.
func terminalDNS(dns string, blockAdult bool) []string {
	var list []string
	for _, part := range strings.Split(dns, ",") {
		if part = strings.TrimSpace(part); part != "" {
			list = append(list, part)
		}
	}
	if blockAdult && (len(list) == 0 || len(list) == 1 && list[0] == config.DefaultDNS) {
		return []string{config.FamilyDNS}
	}
	return list
}

// cacheDir holds the crash files and the routing data of -direct-country:
// fortiva-terminal in the user's cache directory, or in the temporary one.
func cacheDir() string {
	base, err := os.UserCacheDir()
	if err != nil {
		base = os.TempDir()
	}
	return filepath.Join(base, "fortiva-terminal")
}

// keepCrash sends the trace of a crash of the program to its file in dir,
// and reports whether the run before this one ended on a crash.
func keepCrash(dir string, logf func(format string, args ...any)) bool {
	err := os.MkdirAll(dir, 0o700)
	crashed := false
	if err == nil {
		crashed, err = engine.CrashOutput(dir, platform)
	}
	if err != nil {
		logf("[terminal] the trace of a crash will not be kept: %v", err)
	}
	if crashed {
		logf("[terminal] the last run ended on a crash; its trace is in %s", filepath.Join(dir, engine.LastCrashFile(platform)))
	}
	return crashed
}

// directCountryOf unpacks the addresses of -direct-country when geoip.dat
// lacks them, points the core at the data that holds them, and returns the
// country, or "" and why it is off, as the router does.
func directCountryOf(code string) (string, error) {
	dir, unpackErr := geopack.Unpack(os.Getenv("XRAY_LOCATION_ASSET"), code, filepath.Join(cacheDir(), "geo"))
	if err := os.Setenv("XRAY_LOCATION_ASSET", dir); err != nil {
		return "", err
	}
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
		if unpackErr != nil {
			err = fmt.Errorf("%w (%v)", err, unpackErr)
		}
		return "", fmt.Errorf("the routing data does not hold its lists: %w", err)
	}
	return strings.ToLower(strings.TrimSpace(code)), nil
}

func setAssetLocation(dir string) error {
	if dir == "" {
		exe, err := os.Executable()
		if err != nil {
			return err
		}
		if exe, err = filepath.EvalSymlinks(exe); err != nil {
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
			return fmt.Errorf("no %s in %s; every routing rule needs it (keep the files of the download together, or pass -assets)", dat, dir)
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
		"platform": platform,
	}
}

func call(args []string) error {
	if len(args) == 0 {
		return errors.New("call needs a method")
	}
	sock, err := socketPath()
	if err != nil {
		return err
	}
	var params any
	if len(args) > 1 {
		params = json.RawMessage(args[1])
	}
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	var out json.RawMessage
	if err := control.Call(ctx, sock, args[0], params, &out); err != nil {
		if !answers(sock) {
			return fmt.Errorf("fortiva-terminal is not running (start it with \"fortiva-terminal run\"): %w", err)
		}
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
