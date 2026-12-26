//go:build darwin && !ios

package engine

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"os/exec"
	"regexp"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"golang.org/x/sys/unix"
	"gvisor.dev/gvisor/pkg/tcpip/stack"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// An estimate of the iOS extension's memory on a Mac, before any phone
// (tunnel-parity-design.md, section 2.19). iOS ends a packet tunnel
// extension whose phys_footprint passes 50 MiB, so that is what this
// reads, with footprint(1), and not the resident size.
//
// The core runs in a process of its own, as in the extension: this test
// starts the test binary again as TestFootprintCore, with one end of the
// packet socket pair (tunfd_darwin_test.go) and the extension's memory
// settings. The apps' side, the doors and the web server stay in this
// process, so their memory is not counted. It reads the core's process
// after each step: started, five doors prepared, attached, 200 open
// connections, a 64 MiB download, a 32 MiB upload and eight 16 MiB
// downloads at once.
//
// It measures and does not pass or fail, so it runs only when asked:
//
//	FORTIVA_FOOTPRINT=1 go test ./internal/engine -run '^TestFootprint$' -count=1 -v
//
// Add -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy for the
// iOS core, whose patches change the TCP buffers. A Mac is not a phone:
// the system libraries and the extension's own Swift are not here, and
// the page size and the allocator differ. The phone's reading decides.

// footprintSpec is what TestFootprint hands the core's process.
type footprintSpec struct {
	URL        string   `json:"url"`
	Link       string   `json:"link"`
	Alternates []string `json:"alternates"`
}

// TestFootprintCore is the core's process of TestFootprint. It reads one
// step at a time from stdin and answers each on descriptor 4. The tunnel's
// end of the socket pair is descriptor 3.
func TestFootprintCore(t *testing.T) {
	raw := os.Getenv("FORTIVA_FOOTPRINT_CORE")
	if raw == "" {
		t.Skip("TestFootprint runs this in a process of its own")
	}
	var spec footprintSpec
	if err := json.Unmarshal([]byte(raw), &spec); err != nil {
		t.Fatal(err)
	}
	// As the binding does: the core's lines go to the ring, not to stdout.
	xlog.RegisterHandler(NewLogSink(nil, false))
	// As the extension passes them to FortivaInit.
	debug.SetMemoryLimit(30 << 20)
	debug.SetGCPercent(10)

	reply := os.NewFile(4, "reply")
	say := func(format string, args ...any) { fmt.Fprintf(reply, format+"\n", args...) }
	e := iosEngine(spec.URL)
	say("ready")
	in := bufio.NewScanner(os.Stdin)
	for in.Scan() {
		switch in.Text() {
		case "prepare":
			st, err := e.Prepare(config.Request{Link: spec.Link, Alternates: spec.Alternates, DNS: []string{resolver}})
			say("%s %v %s", st.State, err, st.Error)
		case "attach":
			st, err := e.Attach(3)
			say("%s %v", st.State, err)
		case "trim":
			// As the binding's call "trimMemory" does, with its most (56),
			// and every connection idle long enough.
			closed, open := e.CloseIdle(0, 56)
			debug.FreeOSMemory()
			say("%d %d", closed, open)
		case "gc":
			runtime.GC()
			var m runtime.MemStats
			runtime.ReadMemStats(&m)
			say("%d %d %d", m.HeapInuse, m.StackInuse, runtime.NumGoroutine())
		case "stop":
			e.Disconnect()
			say("ok")
			return
		}
	}
}

// footprintOf reads pid's phys_footprint and its peak, in bytes, with
// footprint(1). With categories it also returns the summary table.
func footprintOf(t *testing.T, pid int, categories bool) (now, peak int64, table string) {
	t.Helper()
	args := []string{"-f", "bytes"}
	if !categories {
		args = append(args, "--noCategories")
	}
	out, err := exec.Command("footprint", append(args, strconv.Itoa(pid))...).CombinedOutput()
	if err != nil {
		t.Fatalf("footprint: %v: %s", err, out)
	}
	read := func(name string) int64 {
		m := regexp.MustCompile(name + `: (\d+) B`).FindSubmatch(out)
		if m == nil {
			t.Fatalf("footprint printed no %s:\n%s", name, out)
		}
		n, _ := strconv.ParseInt(string(m[1]), 10, 64)
		return n
	}
	return read("phys_footprint"), read("phys_footprint_peak"), string(out)
}

func TestFootprint(t *testing.T) {
	if os.Getenv("FORTIVA_FOOTPRINT") != "1" {
		t.Skip("set FORTIVA_FOOTPRINT=1 to measure the core's memory")
	}
	xlog.RegisterHandler(NewLogSink(nil, false))
	addr, url := footprintWeb(t)
	var links []string
	for range 5 {
		link, closeDoor := door(t, addr)
		t.Cleanup(closeDoor)
		links = append(links, link)
	}
	r := startFootprintCore(t, url, links)
	r.measure("started: the Go runtime and every package loaded")
	_, _, table := footprintOf(t, r.pid(), true)
	t.Logf("the core's process at start, by category:\n%s", firstLines(table, 18))

	if got := r.step("prepare"); !strings.HasPrefix(got, "connecting <nil>") {
		t.Fatalf("prepare: %s", got)
	}
	r.measure("five doors prepared, as a group")
	if got := r.step("attach"); got != "connected <nil>" {
		t.Fatalf("attach: %s", got)
	}
	r.measure("attached to the packet socket")

	// 200 connections through the tunnel, each with one request answered,
	// held open.
	open := r.hold(200)
	r.measure("200 connections open")
	for _, c := range open {
		c.Close()
	}

	request(t, r.s, "GET /down?n="+strconv.Itoa(64<<20)+" HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n", 64<<20).Close()
	r.measure("after a 64 MiB download")

	up := 32 << 20
	c := request(t, r.s, "POST /up HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\nContent-Length: "+strconv.Itoa(up)+"\r\n\r\n", -up)
	c.Close()
	r.measure("after a 32 MiB upload")

	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() {
			if c := request(t, r.s, "GET /down?n="+strconv.Itoa(16<<20)+" HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n", 16<<20); c != nil {
				c.Close()
			}
		})
	}
	wg.Wait()
	r.measure("after eight 16 MiB downloads at once")
	r.step("stop")
	t.Log("\n" + r.table())
}

// TestFootprintPerConnection measures what one open connection costs the
// core's process on an xhttp-reality door, beside a plain VLESS door
// (issue #524). It reads the process with more and more connections open, each
// with one request answered, and prints the cost of one connection
// between the first count and the last. Like TestFootprint it measures
// and does not pass or fail:
//
//	FORTIVA_FOOTPRINT=1 go test ./internal/engine -run '^TestFootprintPerConnection$' -count=1 -v
//
// with the -modfile and -tags of the iOS core. The counts are 100, 150
// and 200, under the iOS core's limit of 224 connections at once, or those
// of FORTIVA_FOOTPRINT_COUNTS, such as "200,300,400". Counts over the
// limit need a staged core with a higher one: the measurement that set
// the limit, on 2026-12-23, ran 200, 300 and 400 on the limit of 512
// (ios/core/patches/xray-tun-tcp-memory.patch).
func TestFootprintPerConnection(t *testing.T) {
	if os.Getenv("FORTIVA_FOOTPRINT") != "1" {
		t.Skip("set FORTIVA_FOOTPRINT=1 to measure the core's memory")
	}
	if raceDetector {
		t.Skip("Xray-core's xhttp client has a data race of its own")
	}
	counts := []int{100, 150, 200}
	if list := os.Getenv("FORTIVA_FOOTPRINT_COUNTS"); list != "" {
		counts = nil
		for _, field := range strings.Split(list, ",") {
			n, err := strconv.Atoi(strings.TrimSpace(field))
			if err != nil || n <= 0 || (len(counts) > 0 && n <= counts[len(counts)-1]) {
				t.Fatalf("FORTIVA_FOOTPRINT_COUNTS: %q is not a list of rising counts", list)
			}
			counts = append(counts, n)
		}
	}
	if len(counts) < 2 {
		t.Fatal("FORTIVA_FOOTPRINT_COUNTS needs two counts or more")
	}
	xlog.RegisterHandler(NewLogSink(nil, false))
	addr, url := footprintWeb(t)
	for _, kind := range []string{"xhttp-reality", "vless"} {
		t.Run(kind, func(t *testing.T) {
			link := footprintDoor(t, kind, addr)
			r := startFootprintCore(t, url, []string{link})
			r.connect()
			base := r.measure("connected")
			var open []net.Conn
			var at []footprintRow
			for _, n := range counts {
				open = append(open, r.hold(n-len(open))...)
				at = append(at, r.measure(fmt.Sprintf("%d connections open", n)))
			}
			for _, c := range open {
				c.Close()
			}
			r.step("stop")
			lo, hi := counts[0], counts[len(counts)-1]
			first, last := at[0], at[len(at)-1]
			t.Logf("\n%s\n  one connection, from %d to %d open: %.1f KiB of footprint, %.1f goroutines; from none to %d: %.1f KiB",
				r.table(), lo, hi,
				float64(last.now-first.now)/float64(hi-lo)/1024, float64(last.gos-first.gos)/float64(hi-lo),
				hi, float64(last.now-base.now)/float64(hi)/1024)
		})
	}
}

// TestFootprintUnderTheConnectionLimit asks for more connections at once
// than the iOS core's TUN inbound takes, through an xhttp-reality door,
// and checks that the core's process stays under 40 MiB with them open.
// iOS ends the extension above 50 MiB, and the extension's Swift and the
// system's libraries come on top (issue #524). With the earlier limit of
// 512, the 400 asked for all opened and the process passed 50 MiB. Then
// it asks the core to end 56 idle connections and give the memory back,
// as the extension does near the limit (the binding's call "trimMemory"),
// and checks that what they held was freed and that the places they held
// are free again.
//
// It runs on the iOS core only, so ios/core/build.sh runs it, and takes
// about 10 seconds.
func TestFootprintUnderTheConnectionLimit(t *testing.T) {
	if !wantIOSCore {
		t.Skip("the limit is the iOS core's (ios/core/patches/xray-tun-tcp-memory.patch); the desktop core takes 65,535 connections at once")
	}
	if raceDetector {
		t.Skip("Xray-core's xhttp client has a data race of its own")
	}
	xlog.RegisterHandler(NewLogSink(nil, false))
	addr, url := footprintWeb(t)
	r := startFootprintCore(t, url, []string{footprintDoor(t, "xhttp-reality", addr)})
	r.connect()
	r.measure("connected")

	const asked = 400
	open := r.holdAtOnce(asked, 5*time.Second)
	full := r.measure(fmt.Sprintf("%d connections asked for at once, %d open", asked, len(open)))
	var closed, before int
	if _, err := fmt.Sscan(r.step("trim"), &closed, &before); err != nil {
		t.Fatalf("trim: %v", err)
	}
	// The phone's apps see their connections closed and close their end.
	opened := len(open)
	open = closeEnded(open)
	trimmed := r.measure(fmt.Sprintf("after trimMemory closed %d of %d", closed, before))
	for _, c := range open {
		c.Close()
	}
	t.Log("\n" + r.table())

	mib := func(n int64) float64 { return float64(n) / (1 << 20) }
	if opened >= asked {
		t.Errorf("all %d connections opened: the TUN inbound took more than its limit", asked)
	}
	if opened < asked/2 {
		t.Errorf("only %d of %d connections opened", opened, asked)
	}
	if full.now >= 40<<20 {
		t.Errorf("the core's process held %.1f MiB with %d connections open, want under 40", mib(full.now), opened)
	}
	if closed != 56 || before != opened || len(open) != opened-closed {
		t.Errorf("trimMemory closed %d of %d, and %d stayed open; want 56 of %d", closed, before, len(open), opened)
	}
	// What the closed connections held is free: their goroutines ended,
	// and the Go heap and stacks in use fell. The footprint falls less at
	// once, because the runtime gives back only whole free pages, and
	// the TUN inbound's stack keeps a closed connection until the app
	// closes its side.
	if full.gos-trimmed.gos < 3*int64(closed) || trimmed.heap+trimmed.stacks >= full.heap+full.stacks {
		t.Errorf("trimMemory freed too little: %d goroutines and %.1f MiB of heap and stacks before, %d and %.1f after",
			full.gos, mib(full.heap+full.stacks), trimmed.gos, mib(trimmed.heap+trimmed.stacks))
	}
	// The places of the connections that ended are free: one more opens.
	if c := request(t, r.s, "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n", 0); c != nil {
		c.Close()
	}
	r.step("stop")
}

// footprintRow is one reading of the core's process: its footprint now
// and at its peak, the Go heap and stacks in use, and its goroutines.
type footprintRow struct {
	step              string
	now, peak         int64
	heap, stacks, gos int64
}

// footprintRun is the core's process of a footprint test, with the
// client's network stack on the other end of its packet socket (s).
type footprintRun struct {
	t       *testing.T
	cmd     *exec.Cmd
	steps   io.Writer
	replies *bufio.Scanner
	s       *stack.Stack
	rows    []footprintRow
}

// footprintWeb is the web server every door sends its traffic to: the
// probe, a download of n bytes and an upload. It returns the address a
// door sends to and the probe's URL.
func footprintWeb(t *testing.T) (addr, url string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/generate_204":
			w.WriteHeader(http.StatusNoContent)
		case "/down":
			n, _ := strconv.ParseInt(r.URL.Query().Get("n"), 10, 64)
			w.Header().Set("Content-Length", strconv.FormatInt(n, 10))
			chunk := make([]byte, 32<<10)
			for n > 0 {
				k := min(n, int64(len(chunk)))
				if _, err := w.Write(chunk[:k]); err != nil {
					return
				}
				n -= k
			}
		case "/up":
			_, _ = io.Copy(io.Discard, r.Body)
			w.WriteHeader(http.StatusNoContent)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return srv.Listener.Addr().String(), "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204"
}

// footprintDoor is a door of kind in this process that sends everything
// to target: "vless", a plain VLESS door (door), or "xhttp-reality", a
// VLESS door over xhttp behind REALITY, which borrows its handshake from
// a local site.
func footprintDoor(t *testing.T, kind, target string) string {
	t.Helper()
	switch kind {
	case "vless":
		link, closeDoor := door(t, target)
		t.Cleanup(closeDoor)
		return link
	case "xhttp-reality":
		site := httptest.NewUnstartedServer(http.NotFoundHandler())
		site.EnableHTTP2 = true
		site.StartTLS()
		t.Cleanup(site.Close)
		private, public := realityKeys(t)
		port := transportDoor(t, target, map[string]any{
			"network": "xhttp", "security": "reality",
			"xhttpSettings": map[string]any{"path": "/x"},
			"realitySettings": map[string]any{
				"target": site.Listener.Addr().String(), "serverNames": []any{"door.example.net"},
				"privateKey": private, "shortIds": []any{""},
			},
		})
		return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=xhttp&path=%%2Fx&security=reality&sni=door.example.net&fp=chrome&pbk=%s&encryption=none#xhttp-reality",
			testUUID, port, public)
	}
	t.Fatalf("no door of kind %q", kind)
	return ""
}

// startFootprintCore starts the core's process (TestFootprintCore) with
// the first of links as the door and the rest as its group, url as the
// probe, and the extension's memory settings, and waits until it is
// ready.
func startFootprintCore(t *testing.T, url string, links []string) *footprintRun {
	t.Helper()
	spec, _ := json.Marshal(footprintSpec{URL: url, Link: links[0], Alternates: links[1:]})
	tun, client := tunPair(t)
	s := clientStack(t, client)
	tunCopy, err := unix.Dup(tun)
	if err != nil {
		t.Fatal(err)
	}
	replyR, replyW, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(os.Args[0], "-test.run=^TestFootprintCore$", "-test.count=1")
	cmd.Env = append(os.Environ(), "FORTIVA_FOOTPRINT_CORE="+string(spec))
	cmd.ExtraFiles = []*os.File{os.NewFile(uintptr(tunCopy), "tun"), replyW}
	cmd.Stderr = os.Stderr
	steps, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	cmd.ExtraFiles[0].Close()
	replyW.Close()
	t.Cleanup(func() {
		steps.Close()
		_ = cmd.Wait()
	})
	r := &footprintRun{t: t, cmd: cmd, steps: steps, replies: bufio.NewScanner(replyR), s: s}
	if got := r.answer(); got != "ready" {
		t.Fatalf("the core's process: %q", got)
	}
	return r
}

func (r *footprintRun) pid() int { return r.cmd.Process.Pid }

func (r *footprintRun) answer() string {
	r.t.Helper()
	if !r.replies.Scan() {
		r.t.Fatalf("the core's process ended: %v", r.replies.Err())
	}
	return r.replies.Text()
}

// step sends one step to the core's process and returns its answer.
func (r *footprintRun) step(name string) string {
	r.t.Helper()
	fmt.Fprintln(r.steps, name)
	return r.answer()
}

// connect prepares the tunnel and attaches it to the packet socket.
func (r *footprintRun) connect() {
	r.t.Helper()
	if got := r.step("prepare"); !strings.HasPrefix(got, "connecting <nil>") {
		r.t.Fatalf("prepare: %s", got)
	}
	if got := r.step("attach"); got != "connected <nil>" {
		r.t.Fatalf("attach: %s", got)
	}
}

// measure reads the core's process after a collection, keeps the reading
// for the table, and returns it.
func (r *footprintRun) measure(name string) footprintRow {
	r.t.Helper()
	row := footprintRow{step: name}
	if _, err := fmt.Sscan(r.step("gc"), &row.heap, &row.stacks, &row.gos); err != nil {
		r.t.Fatalf("the core's memory statistics: %v", err)
	}
	row.now, row.peak, _ = footprintOf(r.t, r.pid(), false)
	r.rows = append(r.rows, row)
	return row
}

// hold opens n connections through the tunnel, one after another, each
// with one request answered, and returns them open.
func (r *footprintRun) hold(n int) []net.Conn {
	r.t.Helper()
	var open []net.Conn
	for i := range n {
		c := request(r.t, r.s, "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\n\r\n", 0)
		if c == nil {
			r.t.Fatalf("connection %d did not open", i)
		}
		open = append(open, c)
	}
	return open
}

// holdAtOnce asks for n connections through the tunnel at once, each with
// one request to answer, and returns the ones that opened and were
// answered within wait, open. A SYN over the TUN inbound's limit is
// dropped, so the rest wait until wait runs out.
func (r *footprintRun) holdAtOnce(n int, wait time.Duration) []net.Conn {
	var mu sync.Mutex
	var open []net.Conn
	var wg sync.WaitGroup
	for range n {
		wg.Go(func() {
			ctx, cancel := context.WithTimeout(context.Background(), wait)
			defer cancel()
			c, err := tryRequest(ctx, r.s, "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\n\r\n", 0)
			if err != nil {
				return
			}
			mu.Lock()
			open = append(open, c)
			mu.Unlock()
		})
	}
	wg.Wait()
	return open
}

// closeEnded closes each of conns the tunnel's side closed, as an app
// does when it reads the end, and returns the others.
func closeEnded(conns []net.Conn) []net.Conn {
	var mu sync.Mutex
	var left []net.Conn
	var wg sync.WaitGroup
	for _, c := range conns {
		wg.Go(func() {
			_ = c.SetReadDeadline(time.Now().Add(500 * time.Millisecond))
			_, err := c.Read(make([]byte, 1))
			if ne, ok := err.(net.Error); ok && ne.Timeout() {
				_ = c.SetReadDeadline(time.Time{})
				mu.Lock()
				left = append(left, c)
				mu.Unlock()
				return
			}
			c.Close()
		})
	}
	wg.Wait()
	return left
}

// table is the readings so far, in MiB.
func (r *footprintRun) table() string {
	var b strings.Builder
	mib := func(n int64) float64 { return float64(n) / (1 << 20) }
	fmt.Fprintf(&b, "the core's process (%s core), after a collection, in MiB:\n", map[bool]string{true: "iOS", false: "desktop"}[wantIOSCore])
	fmt.Fprintf(&b, "  %-50s %9s %6s %6s %7s %10s\n", "", "footprint", "peak", "heap", "stacks", "goroutines")
	for _, row := range r.rows {
		fmt.Fprintf(&b, "  %-50s %9.1f %6.1f %6.1f %7.1f %10d\n", row.step, mib(row.now), mib(row.peak), mib(row.heap), mib(row.stacks), row.gos)
	}
	return b.String()
}

// request sends text through the tunnel to the web server and reads the
// answer (tryRequest), within 60 seconds. It returns the open connection,
// or nil after a failure it has reported.
func request(t *testing.T, s *stack.Stack, text string, body int) net.Conn {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	conn, err := tryRequest(ctx, s, text, body)
	if err != nil {
		t.Error(err)
		return nil
	}
	return conn
}

// tryRequest sends text through the tunnel to the web server and reads the
// answer, before ctx ends. With body > 0 it reads that many bytes of body;
// with body < 0 it sends -body bytes after text and then reads the answer.
// It returns the open connection.
func tryRequest(ctx context.Context, s *stack.Stack, text string, body int) (net.Conn, error) {
	conn, err := dial(ctx, s, netip.MustParseAddrPort(resolver+":53"))
	if err != nil {
		return nil, fmt.Errorf("dial through the tunnel: %w", err)
	}
	deadline, _ := ctx.Deadline()
	_ = conn.SetDeadline(deadline)
	fail := func(step string, err error) (net.Conn, error) {
		conn.Close()
		return nil, fmt.Errorf("%s: %w", step, err)
	}
	if _, err := io.WriteString(conn, text); err != nil {
		return fail("write", err)
	}
	if body < 0 {
		if _, err := io.CopyN(conn, zeros{}, int64(-body)); err != nil {
			return fail("upload", err)
		}
	}
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		return fail("read the answer", err)
	}
	if body > 0 {
		n, err := io.Copy(io.Discard, resp.Body)
		if err != nil || n != int64(body) {
			resp.Body.Close()
			return fail("download", fmt.Errorf("%d bytes of %d: %v", n, body, err))
		}
	}
	resp.Body.Close()
	_ = conn.SetDeadline(time.Time{})
	return conn, nil
}

type zeros struct{}

func (zeros) Read(p []byte) (int, error) {
	clear(p)
	return len(p), nil
}

func firstLines(s string, n int) string {
	lines := strings.SplitN(s, "\n", n+1)
	if len(lines) > n {
		lines = lines[:n]
	}
	return strings.Join(lines, "\n")
}
