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
// Add -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl for the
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

	// The web server every door sends its traffic to: the probe, a
	// download of n bytes and an upload.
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
	url := "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204"

	var links []string
	for range 5 {
		link, closeDoor := door(t, srv.Listener.Addr().String())
		t.Cleanup(closeDoor)
		links = append(links, link)
	}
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
	replies := bufio.NewScanner(replyR)
	answer := func() string {
		if !replies.Scan() {
			t.Fatalf("the core's process ended: %v", replies.Err())
		}
		return replies.Text()
	}
	step := func(name string) string {
		fmt.Fprintln(steps, name)
		return answer()
	}

	type row struct {
		step              string
		now, peak         int64
		heap, stacks, gos int64
	}
	var rows []row
	measure := func(name string) {
		var r row
		if _, err := fmt.Sscan(step("gc"), &r.heap, &r.stacks, &r.gos); err != nil {
			t.Fatalf("the core's memory statistics: %v", err)
		}
		r.step = name
		r.now, r.peak, _ = footprintOf(t, cmd.Process.Pid, false)
		rows = append(rows, r)
	}

	if got := answer(); got != "ready" {
		t.Fatalf("the core's process: %q", got)
	}
	measure("started: the Go runtime and every package loaded")
	_, _, table := footprintOf(t, cmd.Process.Pid, true)
	t.Logf("the core's process at start, by category:\n%s", firstLines(table, 18))

	if got := step("prepare"); !strings.HasPrefix(got, "connecting <nil>") {
		t.Fatalf("prepare: %s", got)
	}
	measure("five doors prepared, as a group")
	if got := step("attach"); got != "connected <nil>" {
		t.Fatalf("attach: %s", got)
	}
	measure("attached to the packet socket")

	// 200 connections through the tunnel, each with one request answered,
	// held open.
	var open []net.Conn
	for i := range 200 {
		c := request(t, s, "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\n\r\n", 0)
		if c == nil {
			t.Fatalf("connection %d did not open", i)
		}
		open = append(open, c)
	}
	measure("200 connections open")
	for _, c := range open {
		c.Close()
	}

	request(t, s, "GET /down?n="+strconv.Itoa(64<<20)+" HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n", 64<<20).Close()
	measure("after a 64 MiB download")

	up := 32 << 20
	c := request(t, s, "POST /up HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\nContent-Length: "+strconv.Itoa(up)+"\r\n\r\n", -up)
	c.Close()
	measure("after a 32 MiB upload")

	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() {
			if c := request(t, s, "GET /down?n="+strconv.Itoa(16<<20)+" HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n", 16<<20); c != nil {
				c.Close()
			}
		})
	}
	wg.Wait()
	measure("after eight 16 MiB downloads at once")
	step("stop")

	var b strings.Builder
	mib := func(n int64) float64 { return float64(n) / (1 << 20) }
	fmt.Fprintf(&b, "the core's process (%s core), after a collection, in MiB:\n", map[bool]string{true: "iOS", false: "desktop"}[wantIOSCore])
	fmt.Fprintf(&b, "  %-50s %9s %6s %6s %7s %10s\n", "", "footprint", "peak", "heap", "stacks", "goroutines")
	for _, r := range rows {
		fmt.Fprintf(&b, "  %-50s %9.1f %6.1f %6.1f %7.1f %10d\n", r.step, mib(r.now), mib(r.peak), mib(r.heap), mib(r.stacks), r.gos)
	}
	t.Log("\n" + b.String())
}

// request sends text through the tunnel to the web server and reads the
// answer. With body > 0 it reads that many bytes of body; with body < 0 it
// sends -body bytes after text and then reads the answer. It returns the
// open connection, or nil after a failure it has reported.
func request(t *testing.T, s *stack.Stack, text string, body int) net.Conn {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	conn, err := dial(ctx, s, netip.MustParseAddrPort(resolver+":53"))
	if err != nil {
		t.Errorf("dial through the tunnel: %v", err)
		return nil
	}
	_ = conn.SetDeadline(time.Now().Add(60 * time.Second))
	if _, err := io.WriteString(conn, text); err != nil {
		t.Errorf("write: %v", err)
		conn.Close()
		return nil
	}
	if body < 0 {
		if _, err := io.CopyN(conn, zeros{}, int64(-body)); err != nil {
			t.Errorf("upload: %v", err)
			conn.Close()
			return nil
		}
	}
	r := bufio.NewReader(conn)
	resp, err := http.ReadResponse(r, nil)
	if err != nil {
		t.Errorf("read the answer: %v", err)
		conn.Close()
		return nil
	}
	if body > 0 {
		n, err := io.Copy(io.Discard, resp.Body)
		if err != nil || n != int64(body) {
			t.Errorf("download: %d bytes of %d: %v", n, body, err)
		}
	}
	resp.Body.Close()
	return conn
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
