// Command doorsweep dials doors the way the iOS app will, before any phone
// does (tunnel-parity-design.md, section 3.2, iOS readiness notes).
//
// For each door in a file it runs two paths of the shared core, on an
// engine set up as the iOS binding sets one up (config.IOSAdapter):
//
//  1. the extension's start up to the utun: Prepare builds the tunnel's
//     configuration, starts the door with nothing captured and fetches the
//     test URL through it, and the tunnel then stops. No utun is attached.
//  2. the app's door check, realPingDetail.
//
// It writes one JSON object per door, in the file's order (see result). It
// never writes a link, a key, an address, a host name or an id: the core's
// words for a failure are scrubbed of them first.
//
//	doorsweep [-timeout 5s] [-url URL] [-nat64 PREFIX] [-parallel 1] [-table] [-assets DIR] FILE
//
// FILE holds one door per line: a share link, or a JSON object
// {"label": ..., "link": ..., "doorOutbound": ...} where doorOutbound is
// the backend's outbound for the door as the app gets it, {"outbound": ...,
// "helper_outbounds": [...]}, written as text or as an object. Blank lines
// and lines starting with # are skipped. A door is known by its line
// number. FILE must be readable by its owner alone (chmod 600) and must not
// be inside a git repository, because real links are credentials.
//
// Build it with the iOS core, so it dials with the same code the framework
// has (windows/core/README.md, "Trying doors with doorsweep").
package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"text/tabwriter"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/binding"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
)

// maxParallel bounds -parallel. Each door at once is one more Xray
// instance and its connections.
const maxParallel = 32

func main() {
	flags := flag.NewFlagSet("doorsweep", flag.ExitOnError)
	var o options
	flags.DurationVar(&o.timeout, "timeout", 5*time.Second, "how long each fetch through a door may take on the start path; the door check keeps the app's 3 seconds")
	flags.StringVar(&o.url, "url", "", "the test URL fetched through each door, which must answer HTTP 204 or 200 (default: the app's probe URLs)")
	flags.StringVar(&o.nat64, "nat64", "", "dial IPv4 addresses through this NAT64 prefix and look door names up to IPv6, as the extension does on a network without IPv4 (such as 64:ff9b::/96)")
	flags.IntVar(&o.parallel, "parallel", 1, fmt.Sprintf("how many doors to dial at once, 1 to %d", maxParallel))
	flags.BoolVar(&o.table, "table", false, "print a table for people instead of one JSON object per door")
	flags.StringVar(&o.assets, "assets", "", "folder with geoip.dat and geosite.dat, which Prepare needs (default: windows/core/.assets, or next to the program)")
	flags.StringVar(&o.splitter, "splitter", "", "the TLS hello split the app sends with every door check, such as tlshello,10-20,1-2 (default: none)")
	flags.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: doorsweep [-timeout 5s] [-url URL] [-nat64 PREFIX] [-parallel 1] [-table] [-assets DIR] [-splitter SPLIT] FILE")
		flags.PrintDefaults()
	}
	_ = flags.Parse(os.Args[1:])
	if flags.NArg() != 1 {
		flags.Usage()
		os.Exit(2)
	}
	if err := run(flags.Arg(0), o, os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, "doorsweep:", err)
		os.Exit(1)
	}
}

type options struct {
	timeout  time.Duration
	url      string
	nat64    string
	parallel int
	table    bool
	assets   string
	splitter string
	// checkWait is how long each door check waits, or 0 for the app's 3
	// seconds. No flag sets it; the tests give a door on this machine
	// longer, as a busy computer can take more than 3 seconds.
	checkWait time.Duration
}

// door is one line of the file.
type door struct {
	Label        string          `json:"label"`
	Link         string          `json:"link"`
	DoorOutbound json.RawMessage `json:"doorOutbound"`
	// line is the door's line number, from 1.
	line int
	// unreadable is a line that starts like a JSON object and is not a
	// door object. Its text is not kept.
	unreadable bool
}

// The classes of a failure, in the error fields of a result.
const (
	// classLink: the line or the link could not be read, or the core has
	// no outbound for the link.
	classLink = "link"
	// classConfig: the tunnel's configuration could not be built.
	classConfig = "config"
	// classStart: the core refused the configuration.
	classStart = "start"
	// classDNS: a name was not found, or its lookup failed.
	classDNS         = "dns"
	classRefused     = "refused"
	classReset       = "reset"
	classUnreachable = "unreachable"
	// classTLS: a TLS or REALITY handshake or certificate failed.
	classTLS     = "tls"
	classTimeout = "timeout"
	// classEOF: the door closed the connection without an answer.
	classEOF = "eof"
	// classHTTP: the test URL answered, with something other than 204 or
	// 200.
	classHTTP  = "http"
	classOther = "other"
)

// pathResult is how one path went for one door.
type pathResult struct {
	OK bool  `json:"ok"`
	Ms int64 `json:"ms"`
	// Error is the class of the failure, and Detail the core's words for
	// it, scrubbed.
	Error  string `json:"error,omitempty"`
	Detail string `json:"detail,omitempty"`
	// Reason is the engine's reason for a failed start: config, start or
	// verify.
	Reason string `json:"reason,omitempty"`
	// TCP and TCPMs: how a plain TCP connection to the door's address went,
	// when the check failed (realPingDetail's "tcp" and "tcpMs").
	TCP   string `json:"tcp,omitempty"`
	TCPMs int64  `json:"tcpMs,omitempty"`
	// ColdMs and Phase, for the check: the timed check's first request
	// alone, when it was answered, and how far the check got
	// (engine.Check.Timed), as Android's check reports them.
	ColdMs *int64 `json:"coldMs,omitempty"`
	Phase  string `json:"phase,omitempty"`
}

// The values of result.DoorOutbound for a door whose line carries the
// backend's outbound.
const (
	// outboundUsed: the tunnel dialled the door with it.
	outboundUsed = "used"
	// outboundUnused: the app's checks refused it (config/doors.go), so
	// the tunnel dialled the link.
	outboundUnused = "unused"
	// outboundRefused: the core would not start with it, so the start
	// dialled the link, as on Android.
	outboundRefused = "refused"
)

// result is one door's line of the report.
type result struct {
	// Index is the door's line number in the file, from 1.
	Index int    `json:"index"`
	Label string `json:"label,omitempty"`
	// Core is the build that dialled: "ios" with the fortiva_nogpl tag,
	// "full" without it.
	Core string `json:"core"`
	// Scheme, Transport and Security are how the start dialled the door:
	// from the backend's outbound when it was used, from the link
	// otherwise. Scheme is the core's protocol name ("shadowsocks" for an
	// ss link), and Security is "tls", "reality" or "none".
	Scheme    string `json:"scheme,omitempty"`
	Transport string `json:"transport,omitempty"`
	Security  string `json:"security,omitempty"`
	// Split is whether the door's TLS hello is cut into pieces: by a
	// fragment or fm parameter of the link, or by the backend's splitter.
	Split bool `json:"split"`
	// DoorOutbound is what became of the backend's outbound on the door's
	// line: used, unused or refused. It is empty when the line has none.
	// The door check never takes one (windows/core/README.md, "Not done
	// yet").
	DoorOutbound string `json:"doorOutbound,omitempty"`
	// OK is whether both paths passed. Ms is the start path's time. Error
	// is the class of the start's failure, or of the check's when only the
	// check failed.
	OK    bool   `json:"ok"`
	Ms    int64  `json:"ms"`
	Error string `json:"error,omitempty"`
	// Start is the extension's start up to the utun, and Check the app's
	// door check.
	Start *pathResult `json:"start"`
	Check *pathResult `json:"check"`
}

func run(path string, o options, out io.Writer) error {
	if o.parallel < 1 || o.parallel > maxParallel {
		return fmt.Errorf("-parallel must be 1 to %d", maxParallel)
	}
	if o.timeout <= 0 {
		return errors.New("-timeout must be more than 0")
	}
	if o.url != "" {
		u, err := url.Parse(o.url)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			return errors.New("-url must be an http or https URL")
		}
	}
	if err := privateFile(path); err != nil {
		return err
	}
	doors, err := readDoors(path)
	if err != nil {
		return err
	}
	if err := setAssets(o.assets); err != nil {
		return err
	}
	// As the iOS binding does, before anything dials, with or without
	// -nat64: the same dialer runs every door.
	engine.InstallNAT64()
	ipv4 := true
	if o.nat64 != "" {
		prefix, err := netip.ParsePrefix(o.nat64)
		if err == nil {
			err = engine.SetNAT64(prefix)
		}
		if err != nil {
			return fmt.Errorf("-nat64: %w", err)
		}
		defer engine.SetNAT64(netip.Prefix{})
		ipv4 = false
	}

	// The core's own log names addresses, so it stays in memory.
	xlog.RegisterHandler(engine.NewLogSink(nil, false))
	s := sweeper{o: o, resolve: func(ctx context.Context, host string) ([]netip.Addr, error) {
		addrs, err := net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		if err != nil {
			return nil, err
		}
		return binding.PreferFamily(addrs, ipv4), nil
	}}

	rep := report{out: out, table: o.table}
	each(doors, o.parallel, s.sweep, rep.add)
	return rep.close()
}

// each runs sweep on every door, at most parallel at once, and hands the
// results to emit in the file's order, each as soon as the ones before it
// are in.
func each(doors []door, parallel int, sweep func(door) result, emit func(result)) {
	type done struct {
		i int
		r result
	}
	jobs := make(chan int)
	finished := make(chan done)
	var wg sync.WaitGroup
	for range min(parallel, len(doors)) {
		wg.Go(func() {
			for i := range jobs {
				finished <- done{i, sweep(doors[i])}
			}
		})
	}
	go func() {
		for i := range doors {
			jobs <- i
		}
		close(jobs)
		wg.Wait()
		close(finished)
	}()
	waiting := map[int]result{}
	next := 0
	for d := range finished {
		waiting[d.i] = d.r
		for r, ok := waiting[next]; ok; r, ok = waiting[next] {
			delete(waiting, next)
			emit(r)
			next++
		}
	}
}

// sweeper dials doors. Each door gets an engine of its own, so that doors
// dialled at once do not replace each other's tunnel, and nothing one door
// left behind reaches the next.
type sweeper struct {
	o       options
	resolve config.Resolver
}

// newEngine is an engine set up as the iOS binding sets one up
// (binding.initWith), with this run's test URL and timeout.
func (s sweeper) newEngine(logs *engine.LogSink) *engine.Engine {
	opts := engine.Options{
		// Capture stays off: doorsweep never calls Attach, and Prepare is
		// the same either way.
		Resolve:       s.resolve,
		Logs:          logs,
		Adapter:       func() config.AdapterSpec { return config.IOSAdapter },
		VerifyTimeout: s.o.timeout,
	}
	if s.o.url != "" {
		opts.VerifyURLs = []string{s.o.url}
		opts.PingURL = s.o.url
	}
	return engine.New(opts)
}

// sweep runs both paths for one door.
func (s sweeper) sweep(d door) result {
	r := result{Index: d.line, Core: coreName}
	if d.unreadable {
		unread := &pathResult{Error: classLink, Detail: "the line is not a door object"}
		r.Error, r.Start, r.Check = classLink, unread, unread
		return r
	}

	// The values the core could quote. The link's name (Remarks) never
	// reaches the core.
	var secrets []string
	l, linkErr := link.Parse(d.Link)
	if linkErr == nil {
		secrets = append(secrets, l.Address, l.ID, l.Password, l.Param("sni"), l.Param("host"), l.Param("path"),
			l.Param("serviceName"), l.Param("pbk"), l.Param("sid"), l.Param("spx"), l.Param("ech"))
	}
	req := config.Request{Link: d.Link}
	if outbound := outboundText(d.DoorOutbound); outbound != "" {
		req.DoorOutbounds = []string{outbound}
		secrets = append(secrets, outboundValues(outbound)...)
	}
	r.Label = scrub(d.Label, secrets)
	r.describe(req, l)

	logs := engine.NewLogSink(nil, false)
	eng := s.newEngine(logs)

	// 1. The extension's start, up to the utun.
	started := time.Now()
	st, err := eng.Prepare(req)
	start := &pathResult{Ms: time.Since(started).Milliseconds()}
	switch {
	case err != nil:
		start.Error = classOther
		if coded := (*control.Error)(nil); errors.As(err, &coded) && coded.Code == control.CodeInvalidLink {
			start.Error = classLink
		}
		start.Detail = scrub(err.Error(), secrets)
	case st.State == engine.Connecting:
		start.OK = true
	default:
		start.Reason = st.Reason
		start.Error = classify(st.Reason, st.Error)
		start.Detail = scrub(st.Error, secrets)
	}
	eng.Disconnect()
	r.Start = start
	if r.DoorOutbound == outboundUsed && outboundsRefused(logs) {
		// The start went on from the link; describe what it dialled.
		r.describe(config.Request{Link: d.Link}, l)
		r.DoorOutbound = outboundRefused
	}

	// 2. The app's door check, with the door's outbound and the split the
	// app sends, as the app runs it (engine.Check).
	c := engine.Check{
		Link:         d.Link,
		DoorOutbound: outboundText(d.DoorOutbound),
		Splitter:     s.o.splitter,
		Timed:        true,
	}
	if s.o.checkWait > 0 {
		ms := s.o.checkWait.Milliseconds()
		c.TimeoutMs = &ms
	}
	detail := eng.CheckDoorDetail(context.Background(), c)
	check := &pathResult{}
	if cold, ok := detail["coldMs"].(int64); ok {
		check.ColdMs = &cold
	}
	check.Phase, _ = detail["phase"].(string)
	if ms, _ := detail["ms"].(int64); ms >= 0 {
		check.OK, check.Ms = true, ms
	} else {
		text, _ := detail["error"].(string)
		check.Ms, _ = detail["elapsedMs"].(int64)
		check.Error = classify("", text)
		check.Detail = scrub(text, secrets)
		check.TCP, _ = detail["tcp"].(string)
		check.TCPMs, _ = detail["tcpMs"].(int64)
	}
	r.Check = check

	// When the door's address refuses a plain TCP connection, the core's
	// HTTP client sees only a connection that closed or stayed silent, and
	// the core's log, which says why, is shared by every door. The plain
	// connection beside the check says why instead, for the check and for
	// a start that dialled the same address, the link's. A door over UDP
	// (mKCP) is left out: its port need not take TCP at all, so a refused
	// TCP connection says nothing of it, and its classes stay the core's.
	if tcpFailures[check.TCP] && !overUDP(l) {
		check.Error = check.TCP
		if start.Reason == engine.ReasonVerify && r.DoorOutbound != outboundUsed {
			start.Error = check.TCP
		}
	}

	r.OK, r.Ms = start.OK && check.OK, start.Ms
	switch {
	case !start.OK:
		r.Error = start.Error
	case !check.OK:
		r.Error = check.Error
	}
	return r
}

// tcpFailures are the outcomes of realPingDetail's plain TCP connection
// (engine.tcpOutcome) that say the door's address cannot be reached. They
// are also class names.
var tcpFailures = map[string]bool{
	classTimeout: true, classRefused: true, classReset: true, classUnreachable: true, classDNS: true,
}

// overUDP reports whether link l dials its door over UDP: mKCP, the only
// UDP transport the link reader takes. l is nil when the link could not be
// read.
func overUDP(l *link.Link) bool {
	return l != nil && l.Network() == "kcp"
}

// outboundsRefused reports whether the engine whose log is logs started the
// doors again from their links because the core refused the backend's
// outbounds. engine.prepare logs this line, and the engine's tests read the
// same words (doors_test.go).
func outboundsRefused(logs *engine.LogSink) bool {
	return slices.ContainsFunc(logs.Tail(0), func(line string) bool {
		return strings.Contains(line, "the backend's door outbounds did not start")
	})
}

// outboundText is the door's outbound as the app sends it, JSON text, or ""
// when the line has none. A file may hold it as text or as an object.
func outboundText(raw json.RawMessage) string {
	if len(raw) == 0 || string(raw) == "null" {
		return ""
	}
	var text string
	if json.Unmarshal(raw, &text) == nil {
		return text
	}
	return string(raw)
}

// placeholder stands for every name while describe builds a door: the build
// needs an address, and a description should look nothing up.
func placeholder(context.Context, string) ([]netip.Addr, error) {
	return []netip.Addr{netip.MustParseAddr("192.0.2.1")}, nil
}

// describe fills r's scheme, transport, security, split and outbound from
// the configuration Prepare builds for req, built here again with no
// lookups. When that cannot be built, the link says what it can. l is nil
// when the link could not be read. What an earlier describe filled in is
// cleared first, so a second one never keeps a value the dial did not use.
func (r *result) describe(req config.Request, l *link.Link) {
	r.Scheme, r.Transport, r.Security, r.Split, r.DoorOutbound = "", "", "", false, ""
	built, err := config.BuildWith(context.Background(), req, placeholder, config.IOSAdapter)
	if err != nil || len(built.Doors) == 0 {
		if l != nil {
			r.Scheme, r.Transport, r.Security = l.Protocol, l.Network(), orNone(l.Security())
		}
		return
	}
	if len(req.DoorOutbounds) > 0 {
		r.DoorOutbound = outboundUnused
		if built.DoorOutbounds {
			r.DoorOutbound = outboundUsed
		}
	}
	for _, o := range built.Config.Outbounds {
		if o.Tag != built.Doors[0] {
			continue
		}
		raw, err := json.Marshal(o)
		if err != nil {
			return
		}
		var seen struct {
			Protocol string `json:"protocol"`
			Stream   struct {
				Network   string `json:"network"`
				Security  string `json:"security"`
				FinalMask struct {
					TCP []mask `json:"tcp"`
				} `json:"finalmask"`
			} `json:"streamSettings"`
		}
		if json.Unmarshal(raw, &seen) != nil {
			return
		}
		r.Scheme, r.Transport, r.Security = seen.Protocol, seen.Stream.Network, orNone(seen.Stream.Security)
		if r.Transport == "" {
			r.Transport = "tcp"
		}
		r.Split = slices.ContainsFunc(seen.Stream.FinalMask.TCP, func(m mask) bool { return m.Type == "fragment" })
		return
	}
}

// mask is one finalmask mask of a door's stream. A "fragment" mask cuts the
// TLS hello: the link's split, or the backend's splitter moved into the
// stream (config/doors.go).
type mask struct {
	Type string `json:"type"`
}

func orNone(security string) string {
	if security == "" {
		return "none"
	}
	return security
}

// settingKeys hold only setting words in a backend outbound, never a value
// that names the door or its user. outboundValues keeps every other string.
var settingKeys = map[string]bool{
	"tag": true, "protocol": true, "network": true, "security": true, "fingerprint": true,
	"flow": true, "encryption": true, "method": true, "type": true, "packets": true,
	"mode": true, "alpn": true, "dialerProxy": true, "domainStrategy": true,
	"length": true, "interval": true, "delay": true,
}

// outboundValues returns the string values of a backend outbound that could
// name the door or its user, for scrub.
func outboundValues(text string) []string {
	var v any
	if json.Unmarshal([]byte(text), &v) != nil {
		return nil
	}
	var out []string
	var walk func(key string, v any)
	walk = func(key string, v any) {
		switch x := v.(type) {
		case map[string]any:
			for k, e := range x {
				walk(k, e)
			}
		case []any:
			for _, e := range x {
				walk(key, e)
			}
		case string:
			if !settingKeys[key] {
				out = append(out, x)
			}
		}
	}
	walk("", v)
	return out
}

// classWords are the words that give a failure its class, tried in order:
// the most specific first. A lookup that timed out is a dns failure, and a
// TLS handshake that timed out in Go's HTTP client ("TLS handshake
// timeout", with no "tls: ") is a timeout.
var classWords = []struct {
	class string
	words []string
}{
	{classLink, []string{"invalid link", "link could not be read"}},
	{classHTTP, []string{"probe answered http"}},
	{classRefused, []string{"connection refused"}},
	{classReset, []string{"connection reset", "broken pipe"}},
	{classUnreachable, []string{"network is unreachable", "no route to host", "host is down", "host is unreachable"}},
	{classDNS, []string{"no such host", "lookup ", "server misbehaving"}},
	{classTLS, []string{"tls: ", "x509", "certificate", "reality"}},
	{classTimeout, []string{"timeout", "deadline exceeded", "no answer in", "timed out"}},
	{classEOF, []string{"eof"}},
}

// classify names the class of a failure from the engine's reason for it
// (empty for a door check) and the core's words.
func classify(reason, text string) string {
	if reason == engine.ReasonStart {
		return classStart
	}
	lower := strings.ToLower(text)
	for _, c := range classWords {
		for _, w := range c.words {
			if strings.Contains(lower, w) {
				return c.class
			}
		}
	}
	if reason == engine.ReasonConfig {
		return classConfig
	}
	return classOther
}

// report writes the results: one JSON object per line as each comes in, or
// a table at the end.
type report struct {
	out   io.Writer
	table bool
	rows  []result
	err   error
}

func (p *report) add(r result) {
	if p.table {
		p.rows = append(p.rows, r)
		return
	}
	if p.err != nil {
		return
	}
	enc := json.NewEncoder(p.out)
	enc.SetEscapeHTML(false)
	p.err = enc.Encode(r)
}

func (p *report) close() error {
	if !p.table {
		return p.err
	}
	fmt.Fprintf(p.out, "core: %s, Xray %s\n", coreBuild, core.Version())
	w := tabwriter.NewWriter(p.out, 0, 0, 2, ' ', 0)
	fmt.Fprintln(w, "LINE\tLABEL\tSCHEME\tTRANSPORT\tSECURITY\tSPLIT\tOUTBOUND\tSTART\tCHECK\t")
	var notes []string
	failed := 0
	for _, r := range p.rows {
		if !r.OK {
			failed++
		}
		split := "no"
		if r.Split {
			split = "yes"
		}
		fmt.Fprintf(w, "%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t\n", r.Index, dash(r.Label), dash(r.Scheme),
			dash(r.Transport), dash(r.Security), split, dash(r.DoorOutbound), short(r.Start), short(r.Check))
		for _, path := range []struct {
			name string
			p    *pathResult
		}{{"start", r.Start}, {"check", r.Check}} {
			if path.p.OK {
				continue
			}
			note := fmt.Sprintf("line %d, %s: %s: %s", r.Index, path.name, path.p.Error, path.p.Detail)
			if path.p.TCP != "" {
				note += fmt.Sprintf(" (plain TCP: %s in %d ms)", path.p.TCP, path.p.TCPMs)
			}
			notes = append(notes, note)
		}
	}
	if err := w.Flush(); err != nil {
		return err
	}
	for _, n := range notes {
		fmt.Fprintln(p.out, "  "+n)
	}
	_, err := fmt.Fprintf(p.out, "%d doors, %d failed\n", len(p.rows), failed)
	return err
}

func dash(s string) string {
	if s == "" {
		return "-"
	}
	return s
}

func short(p *pathResult) string {
	if p.OK {
		return fmt.Sprintf("pass %d ms", p.Ms)
	}
	return fmt.Sprintf("%s %d ms", p.Error, p.Ms)
}

// privateFile refuses a file others can read, or one inside a git
// repository, where a link could be committed by mistake. Both the path
// as given and the file's real path, with every symlink resolved, are
// checked: a file stored in a repository and reached through a symlinked
// folder outside it is still in the repository.
func privateFile(path string) error {
	info, err := os.Stat(path)
	if err != nil {
		return err
	}
	if info.Mode().Perm()&0o077 != 0 {
		return fmt.Errorf("%s can be read by others; run chmod 600 on it", path)
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		return err
	}
	real, err := filepath.EvalSymlinks(abs)
	if err != nil {
		return err
	}
	for _, file := range []string{abs, real} {
		for dir := filepath.Dir(file); ; dir = filepath.Dir(dir) {
			if _, err := os.Stat(filepath.Join(dir, ".git")); err == nil {
				return fmt.Errorf("%s is inside the git repository %s; keep links outside every repository", path, dir)
			}
			if parent := filepath.Dir(dir); parent == dir {
				break
			}
		}
	}
	return nil
}

// readDoors reads the file, keeping each door's line number. A line that
// cannot be read is kept as an unreadable door, without its text.
func readDoors(path string) ([]door, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var doors []door
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64<<10), 1<<20)
	for n := 1; sc.Scan(); n++ {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		d := door{Link: line}
		if strings.HasPrefix(line, "{") {
			d = door{}
			dec := json.NewDecoder(bytes.NewReader([]byte(line)))
			dec.DisallowUnknownFields()
			if err := dec.Decode(&d); err != nil || dec.More() {
				d = door{unreadable: true}
			}
		}
		d.line = n
		doors = append(doors, d)
	}
	if err := sc.Err(); err != nil {
		return nil, err
	}
	if len(doors) == 0 {
		return nil, errors.New("the file holds no door")
	}
	return doors, nil
}

// setAssets tells the core where the routing data is, which the tunnel's
// rules need.
func setAssets(dir string) error {
	var candidates []string
	if dir != "" {
		candidates = []string{dir}
	} else if v := os.Getenv("XRAY_LOCATION_ASSET"); v != "" {
		candidates = []string{v}
	} else {
		candidates = append(candidates, ".assets")
		if exe, err := os.Executable(); err == nil {
			candidates = append(candidates, filepath.Dir(exe))
		}
	}
	for _, c := range candidates {
		if _, err := os.Stat(filepath.Join(c, "geosite.dat")); err == nil {
			abs, err := filepath.Abs(c)
			if err != nil {
				return err
			}
			return os.Setenv("XRAY_LOCATION_ASSET", abs)
		}
	}
	return errors.New("no geoip.dat and geosite.dat found; pass -assets (windows/core/stage.sh stages them in windows/core/.assets)")
}

var (
	uuidText = regexp.MustCompile(`[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}`)
	// ipv6Text takes an IPv6 address whole, also when it ends in a dotted
	// IPv4 address, as Go prints an IPv4-mapped one ([::ffff:a.b.c.d]).
	// The dotted form comes first, so its IPv4 part is not cut off and
	// left behind.
	ipv6Text = regexp.MustCompile(`\[?[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){1,6}:\d{1,3}(?:\.\d{1,3}){3}(?:%[0-9A-Za-z]+)?\]?` +
		`|\[?[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?:%[0-9A-Za-z]+)?\]?`)
	ipv4Text  = regexp.MustCompile(`\b(?:\d{1,3}\.){3}\d{1,3}\b`)
	hostText  = regexp.MustCompile(`\b(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\b`)
	spaceText = regexp.MustCompile(`\s+`)
)

// scrub takes out of a text everything that could name a door or a
// person: the values of the door's link and outbound, ids, addresses and
// host names. What is left of an error is the kind of failure.
func scrub(text string, secrets []string) string {
	// The longest first, so that a value inside another one does not leave
	// the rest of the longer one behind.
	secrets = slices.Clone(secrets)
	slices.SortFunc(secrets, func(a, b string) int { return len(b) - len(a) })
	for _, s := range secrets {
		if len(s) >= 3 {
			text = strings.ReplaceAll(text, s, "<link value>")
		}
	}
	text = uuidText.ReplaceAllString(text, "<id>")
	text = ipv6Text.ReplaceAllStringFunc(text, func(m string) string {
		// Two colons in a row or at least two colons: an address, not a
		// "key: value" pair.
		if strings.Count(m, ":") >= 2 && (strings.Contains(m, "::") || len(strings.Trim(m, "[]")) > 6) {
			return "<address>"
		}
		return m
	})
	text = ipv4Text.ReplaceAllString(text, "<address>")
	text = hostText.ReplaceAllString(text, "<name>")
	text = strings.TrimSpace(spaceText.ReplaceAllString(text, " "))
	if len(text) > 160 {
		text = "..." + text[len(text)-157:]
	}
	return text
}
