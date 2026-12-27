package fortivacore

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The vectors of engine.CrashSummary's test in windows/core/internal/engine
// (crash_summary_test.go), copied, so the Android core's summary leaves
// out what the other platforms' does. TestTheSummaryIsTheOneOfTheOtherCores
// checks that the code is the same too.

// Traces as the Go runtime writes them, from crashes of a test program
// with go1.26 (paths shortened, names made xray's).
const (
	// The memory ran out under a limit on Linux. The runtime prints every
	// goroutine, each head with gp= and m=, and its own frames first.
	outOfMemoryTrace = `runtime: out of memory: cannot allocate 67108864-byte block (272105472 in use)
fatal error: out of memory

goroutine 1 gp=0x1f072b88c1e0 m=2 mp=0x1f072b8e0808 [running]:
runtime.throw({0xc123b?, 0x2000?})
	/usr/local/go/src/runtime/panic.go:1229 +0x38 fp=0x1f072b9a2d40 sp=0x1f072b9a2d10 pc=0x82678
runtime.(*mcache).allocLarge(0x1f072b88c1e0?, 0x4000000, 0x1)
	/usr/local/go/src/runtime/mcache.go:259 +0x1dc fp=0x1f072b9a2d90 sp=0x1f072b9a2d40 pc=0x2ac3c
runtime.mallocgc(0x4000000, 0xa8f40, 0x1)
	/usr/local/go/src/runtime/malloc.go:1156 +0xbc fp=0x1f072b9a2e10 sp=0x1f072b9a2de0 pc=0x811fc
runtime.makeslice(0x1f072b9aa090?, 0xffff8c301820?, 0x1f072b8dc6b8?)
	/usr/local/go/src/runtime/slice.go:117 +0x50 fp=0x1f072b9a2e40 sp=0x1f072b9a2e10 pc=0x83ba0
github.com/xtls/xray-core/common/buf.NewWithSize(...)
	/build/xray-core/common/buf/buffer.go:58
github.com/xtls/xray-core/transport/internet/splithttp.(*uploadQueue).Push(0x1f072b9a8000, {0x1f072b9b4000, 0x4000000, 0x4000000})
	/build/xray-core/transport/internet/splithttp/upload_queue.go:61 +0x2c8 fp=0x1f072b9a2f10 sp=0x1f072b9a2e40 pc=0x93d98
runtime.goexit({})
	/usr/local/go/src/runtime/asm_arm64.s:1447 +0x4 fp=0x1f072b9a2fd0 sp=0x1f072b9a2fd0 pc=0x88184

goroutine 2 gp=0x1f072b88c780 m=nil [force gc (idle)]:
runtime.gopark(0x0?, 0x0?, 0x0?, 0x0?, 0x0?)
	/usr/local/go/src/runtime/proc.go:462 +0xbc fp=0x1f072b8dcf90 sp=0x1f072b8dcf70 pc=0x8274c
created by runtime.init.7 in goroutine 1
	/usr/local/go/src/runtime/proc.go:363 +0x24
`

	// A nil pointer in a package of xray, on a goroutine of its own.
	nilPointerTrace = `panic: runtime error: invalid memory address or nil pointer dereference
[signal SIGSEGV: segmentation violation code=0x2 addr=0x0 pc=0x100d70ab4]

goroutine 34 [running]:
github.com/xtls/xray-core/app/dispatcher.(*DefaultDispatcher).routedDispatch(...)
	/build/xray-core/app/dispatcher/default.go:14
github.com/xtls/xray-core/app/dispatcher.(*DefaultDispatcher).Dispatch.func1()
	/build/xray-core/app/dispatcher/default.go:26 +0x44
created by github.com/xtls/xray-core/app/dispatcher.(*DefaultDispatcher).Dispatch in goroutine 1
	/build/xray-core/app/dispatcher/default.go:24 +0xac
`

	// Two goroutines wrote one map. The runtime's own frame comes first.
	concurrentMapTrace = `fatal error: concurrent map writes

goroutine 14 [running]:
internal/runtime/maps.fatal({0x104e57e60?, 0x0?})
	/usr/local/go/src/runtime/panic.go:1181 +0x20
github.com/xtls/xray-core/app/stats.(*Manager).RegisterCounter(0x14000132000, {0x14000220150, 0x1c})
	/build/xray-core/app/stats/stats.go:37 +0x80
created by github.com/xtls/xray-core/app/stats.(*Manager).Start in goroutine 1
	/build/xray-core/app/stats/stats.go:34 +0x1e8

goroutine 1 [sleep]:
time.Sleep(0x3b9aca00)
	/usr/local/go/src/runtime/time.go:363 +0x150
`

	// Every goroutine waits, so none was running.
	asleepTrace = `fatal error: all goroutines are asleep - deadlock!

goroutine 1 [chan receive]:
github.com/xtls/xray-core/core.(*Instance).Close({0x16dad75ef?, 0x67b880cae1e0?})
	/build/xray-core/core/xray.go:44 +0x178
main.main()
	/build/cmd/fortiva-core/main.go:9 +0x34
`

	// A panic whose message names a door's address, a host and a resolver.
	addressPanicTrace = `panic: dial tcp 192.0.2.10:443 via proxy.example.com:8443 failed: lookup cdn.example.net on [2001:db8::53]:53: no such host

goroutine 1 [running]:
github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine.(*Engine).Connect({0x16f6d75f7?, 0x70304be361e0?})
	/build/windows/core/internal/engine/engine.go:52 +0x280
main.main()
	/build/cmd/fortiva-core/main.go:9 +0x34
`

	// A panic on a file that could not be opened. The names of its
	// folders hold spaces, as an account's folder and an install folder
	// can.
	openFileTrace = `panic: open /Users/Jane Doe/Fortiva VPN/geoip.dat: no such file or directory

goroutine 1 [running]:
github.com/xtls/xray-core/common/platform/filesystem.ReadAsset({0x10278e465?, 0x40071bfa1e0?})
	/build/xray-core/common/platform/filesystem/file.go:8 +0x70
main.main()
	/build/cmd/fortiva-core/main.go:14 +0x28
`

	// A panic again in a deferred call: the frame of the builtin panic is
	// between the two.
	repanicTrace = `panic: first [recovered, repanicked]

goroutine 1 [running]:
panic({0x10068d320?, 0x1006a5190?})
	/usr/local/go/src/runtime/panic.go:860 +0x12c
github.com/xtls/xray-core/common/task.Run.func3()
	/build/xray-core/common/task/task.go:56 +0x20
`
)

func TestCrashSummaryOfRealTraces(t *testing.T) {
	for _, c := range []struct {
		name, trace, line, fn string
	}{
		{"out of memory", outOfMemoryTrace,
			"fatal error: out of memory",
			"github.com/xtls/xray-core/common/buf.NewWithSize"},
		{"a nil pointer in xray", nilPointerTrace,
			"panic: runtime error: invalid memory address or nil pointer dereference",
			"github.com/xtls/xray-core/app/dispatcher.(*DefaultDispatcher).routedDispatch"},
		{"concurrent map writes", concurrentMapTrace,
			"fatal error: concurrent map writes",
			"github.com/xtls/xray-core/app/stats.(*Manager).RegisterCounter"},
		{"all goroutines asleep", asleepTrace,
			"fatal error: all goroutines are asleep - deadlock!",
			""},
		{"an address and a host in the message", addressPanicTrace,
			"panic: dial tcp <removed> via <removed> failed: lookup <removed> on <removed>: no such host",
			"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine.(*Engine).Connect"},
		{"a path with spaces in the message", openFileTrace,
			"panic: open <removed>: no such file or directory",
			"github.com/xtls/xray-core/common/platform/filesystem.ReadAsset"},
		{"a panic in a deferred call", repanicTrace,
			"panic: first [recovered, repanicked]",
			"github.com/xtls/xray-core/common/task.Run.func3"},
	} {
		t.Run(c.name, func(t *testing.T) {
			line, fn := crashSummary(c.trace)
			if line != c.line {
				t.Errorf("line %q, want %q", line, c.line)
			}
			if fn != c.fn {
				t.Errorf("fn %q, want %q", fn, c.fn)
			}
		})
	}
}

// Nothing of an address, a host, a port, a link, a path or an id is left
// in the line.
func TestCrashSummaryTakesOutWhatNamesASiteOrThePerson(t *testing.T) {
	for _, c := range []struct {
		name, message, line string
		gone                []string
	}{
		{"IPv4 with a port", "dial tcp 198.51.100.7:8443: i/o timeout",
			"dial tcp <removed>: i/o timeout", []string{"198.51.100", "8443"}},
		{"IPv6 in brackets with a zone and a port", "read udp [fe80::1%en0]:5353: refused",
			"read udp <removed>: refused", []string{"fe80", "en0", "5353"}},
		{"a full IPv6 address", "no route to 2001:db8:85a3:0:0:8a2e:370:7334 now",
			"no route to <removed> now", []string{"2001", "7334"}},
		{"a short IPv6 address", "bad address 2001:db8::1 here",
			"bad address <removed> here", []string{"2001", "db8"}},
		{"an IPv4 address inside IPv6", "from ::ffff:203.0.113.9 refused",
			"from <removed>:<removed> refused", []string{"203.0.113", "ffff"}},
		{"a host with a port", "tls: handshake with edge-1.example.org:443 failed",
			"tls: handshake with <removed> failed", []string{"example", "443"}},
		{"a host in another script", "lookup пример.испытание failed",
			"lookup <removed> failed", []string{"пример"}},
		{"a URL", "get https://example.com/path?q=1: EOF",
			"get <removed> EOF", []string{"example", "path"}},
		{"a door's link", "bad link vless://00000000-0000-4000-8000-000000000001@door.example.net:443?security=reality#name",
			"bad link <removed>", []string{"vless", "00000000", "door", "reality"}},
		{"a UUID", "unknown user 6f1c8a2e-1d4b-4c0e-9a7f-2b3c4d5e6f70",
			"unknown user <removed>", []string{"6f1c8a2e", "6f70"}},
		{"an email address", "mail for someone@example.com bounced",
			"mail for <removed> bounced", []string{"someone", "example"}},
		{"a macOS path", "open /Users/someone/Library/state.json: permission denied",
			"open <removed>: permission denied", []string{"someone", "Library"}},
		{"a Windows path", `open C:\Users\someone\AppData\x.txt: denied`,
			"open <removed>: denied", []string{"someone", "AppData"}},
		{"a Windows path with spaces", `open C:\Users\Jane Doe\Apps\Fortiva VPN\geoip.dat: The system cannot find the file specified.`,
			"open <removed>: The system cannot find the file specified.", []string{"Jane", "Doe", "Apps", "VPN", "geoip"}},
		{"a macOS path with spaces", "open /Users/Jane Doe/Library/Application Support/x.dat: permission denied",
			"open <removed>: permission denied", []string{"Jane", "Doe", "Library", "Support"}},
		{"a path with a name in another script", "open /Users/کاربر نمونه/Library/x: denied",
			"open <removed>: denied", []string{"کاربر", "نمونه", "Library"}},
		{"a path in double quotes", `open "C:\\Users\\Jane Doe\\x.dat" failed`,
			`open "<removed>" failed`, []string{"Jane", "Doe"}},
		{"a path in single quotes", `open '/Users/Jane O'Doe Smith/x': denied`,
			`open '<removed>: denied`, []string{"Jane", "Doe", "Smith"}},
		{"a path to the end of the line", "cannot read /Volumes/Jane Doe's Disk/state.json",
			"cannot read <removed>", []string{"Jane", "Doe", "Disk"}},
		{"a Windows path with forward slashes", "open C:/Users/someone/x.dat: denied",
			"open <removed>: denied", []string{"someone", "Users"}},
		{"a path on a share", `open \\JANE-PC\Users\Jane Doe\x.dat: denied`,
			"open <removed>: denied", []string{"JANE", "Jane", "Doe"}},
		{"a file link", "open file:///C:/Users/Jane Doe/x.dat: denied",
			"open <removed>: denied", []string{"file", "Jane", "Doe"}},
		{"a path from the home folder", "open ~/Jane Doe/x.dat: denied",
			"open <removed>: denied", []string{"Jane", "Doe"}},
		{"a link with spaces in double quotes", `parse "vless://00000000-0000-4000-8000-000000000001@door.example.net:443#Jane Doe 1": bad`,
			`parse "<removed>": bad`, []string{"vless", "door", "Jane", "Doe"}},
		{"a MAC address", "no link aa:bb:cc:dd:ee:ff found",
			"no link <removed> found", []string{"aa:bb", "ee:ff"}},
		{"a port alone", "listen tcp :10808: bind: address already in use",
			"listen tcp : bind: address already in use", []string{"10808"}},
		{"control and direction characters", "bad\x1b[31m \u202ename\u202c\x00 here",
			"bad [31m name here", []string{"\x1b", "\u202e", "\x00"}},
		{"a path right after a colon", "config:/Users/someone/Library/x: denied",
			"config:<removed>: denied", []string{"someone", "Library"}},
		{"a path right after a hyphen", "-/Users/someone/x",
			"-<removed>", []string{"someone"}},
		{"a path from the folder above", "open ../someone/x: gone",
			"open <removed>: gone", []string{"someone"}},
		{"another account's home folder", "open ~someone/x/y: gone",
			"open <removed>: gone", []string{"someone"}},
		{"a path from the folder of the accounts", "open Users/someone/notes.txt: y",
			"open <removed>: y", []string{"someone", "notes"}},
		{"a Windows path with no drive", `open \Users\Someone\x.txt: y`,
			"open <removed>: y", []string{"Someone"}},
		{"a link with no scheme", "request to example.com/watch?v=abc123 x",
			"request to <removed> x", []string{"example", "watch", "abc123"}},
		{"a page with no scheme", "request to example.com/someone/page.html x",
			"request to <removed> x", []string{"example", "someone"}},
		{"a link inside another link", "get https%3A%2F%2Fexample.com%2Fwatch x",
			"get <removed> x", []string{"example", "watch"}},
		{"an email address with a percent code", "user someone%40example.com x",
			"user <removed> x", []string{"someone", "example"}},
		{"an IPv4 address after a letter", "ip192.0.2.1 x",
			"ip<removed> x", []string{"192.0"}},
		{"an IPv4 address before an underscore", "192.0.2.1_443 x",
			"<removed>_443 x", []string{"192.0"}},
		{"an IPv4 address with a path", "192.0.2.1:443/someone?x=1 y",
			"<removed> y", []string{"192.0", "someone"}},
		{"a UUID after an underscore", "id_3f2b6a1e-1c2d-4e5f-8a9b-0c1d2e3f4a5b x",
			"id_<removed> x", []string{"3f2b6a1e", "4a5b"}},
		{"a UUID without hyphens", "id 3f2b6a1e1c2d4e5f8a9b0c1d2e3f4a5b x",
			"id <removed> x", []string{"3f2b6a1e", "4a5b"}},
		{"a longer run of hex digits", "key 3f2b6a1e1c2d4e5f8a9b0c1d2e3f4a5b3f2b6a1e1c2d4e5f x",
			"key <removed> x", []string{"3f2b6a1e", "4e5f"}},
		{"a name of one label", "lookup homeserver on 192.0.2.1:53: no",
			"lookup <removed> on <removed>: no", []string{"homeserver", "192.0"}},
		{"a Go package keeps its path", "bad import github.com/xtls/xray-core/common/buf x",
			"bad import <removed>/xtls/xray-core/common/buf x", nil},
		{"Go's own words stay", "read tcp: i/o timeout and/or EOF, 100% of 3.5 GB is used, index out of range [5] with length 3",
			"read tcp: i/o timeout and/or EOF, 100% of 3.5 GB is used, index out of range [5] with length 3", nil},
		{"what is no address stays", "runtime error: slice bounds out of range [:5] with capacity 3 at 12:34:56",
			"runtime error: slice bounds out of range [:5] with capacity 3 at 12:34:56", nil},
		{"a slash that is no path stays", "read: i/o timeout after 3 / 4 tries over TCP/IP",
			"read: i/o timeout after 3 / 4 tries over TCP/IP", nil},
	} {
		t.Run(c.name, func(t *testing.T) {
			line, _ := crashSummary("panic: " + c.message + "\n\ngoroutine 1 [running]:\nmain.main()\n")
			if want := "panic: " + c.line; line != want {
				t.Errorf("line %q, want %q", line, want)
			}
			for _, g := range c.gone {
				if strings.Contains(line, g) {
					t.Errorf("line %q still holds %q", line, g)
				}
			}
		})
	}
}

// A trace the runtime did not finish writing, or that lastCrashSummary
// read only the start of.
func TestCrashSummaryOfACutTrace(t *testing.T) {
	for _, c := range []struct {
		name, trace, line, fn string
	}{
		{"inside the first line, in an address",
			"panic: dial tcp 198.51.100.7:44",
			"panic: dial tcp", ""},
		{"inside the first line, in a host",
			"panic: lookup door-7.exam",
			"panic: lookup", ""},
		{"inside the first line, in a path with spaces",
			`panic: open C:\Users\Jane Do`,
			"panic: open <removed>", ""},
		{"after the first line",
			"fatal error: out of memory\n",
			"fatal error: out of memory", ""},
		{"after the goroutine's head",
			"fatal error: concurrent map writes\n\ngoroutine 14 [running]:\n",
			"fatal error: concurrent map writes", ""},
		{"inside the name of the frame",
			"panic: boom\n\ngoroutine 9 [running]:\ngithub.com/xtls/xray-core/proxy/vless/outbound.(*Handler).Pro",
			"panic: boom", ""},
		{"inside the arguments of the frame",
			"panic: boom\n\ngoroutine 9 [running]:\ngithub.com/xtls/xray-core/proxy/vless/outbound.(*Handler).Process(0x1400",
			"panic: boom", "github.com/xtls/xray-core/proxy/vless/outbound.(*Handler).Process"},
		{"among the runtime's frames",
			"fatal error: out of memory\n\ngoroutine 1 [running]:\nruntime.throw({0xc123b?, 0x2000?})\n\t/usr/local/go/src/runtime/panic.go:1229 +0x38\nruntime.mallocgc(0x4000",
			"fatal error: out of memory", "runtime.throw"},
		{"nothing", "", "", ""},
	} {
		t.Run(c.name, func(t *testing.T) {
			line, fn := crashSummary(c.trace)
			if line != c.line || fn != c.fn {
				t.Errorf("got %q %q, want %q %q", line, fn, c.line, c.fn)
			}
		})
	}
}

func TestCrashSummaryOfOtherShapes(t *testing.T) {
	long := "github.com/xtls/xray-core/transport/internet/splithttp." + strings.Repeat("a", 100) + ".(*Client).OpenStream.func1"
	for _, c := range []struct {
		name, trace, line, fn string
	}{
		{"no panic line: the first line that is not empty",
			"\n\nSIGSEGV: segmentation violation\nPC=0x1009f4 m=0 sigcode=1\n\ngoroutine 0 [idle]:\n",
			"SIGSEGV: segmentation violation", ""},
		{"a goroutine locked to its thread",
			"panic: x\n\ngoroutine 1 [running, locked to thread]:\nmain.main()\n",
			"panic: x", "main.main"},
		{"a frame that is no Go function",
			"panic: x\n\ngoroutine 1 [running]:\n_cgo_topofstack 192.0.2.1(0x1)\n",
			"panic: x", ""},
		{"a generic function and a method value",
			"panic: x\n\ngoroutine 1 [running]:\ngopkg.in/yaml%2ev3.decode[...].T.M-fm({0x1})\n",
			"panic: x", "gopkg.in/yaml%2ev3.decode[...].T.M-fm"},
		{"a long name keeps its end",
			"panic: x\n\ngoroutine 1 [running]:\n" + long + "()\n",
			"panic: x", long[len(long)-120:]},
		{"a long line keeps its start",
			"panic: " + strings.Repeat("ab ", 60) + "\n",
			"panic: " + strings.Repeat("ab ", 37) + "ab", ""},
	} {
		t.Run(c.name, func(t *testing.T) {
			line, fn := crashSummary(c.trace)
			if line != c.line || fn != c.fn {
				t.Errorf("got %q %q, want %q %q", line, fn, c.line, c.fn)
			}
			if len([]rune(line)) > 120 || len([]rune(fn)) > 120 {
				t.Errorf("longer than 120: %d %d", len([]rune(line)), len([]rune(fn)))
			}
		})
	}
}

func TestLastCrashSummaryReadsTheLastCrash(t *testing.T) {
	dir := t.TempDir()
	if line, fn := lastCrashSummary(dir, "test"); line != "" || fn != "" {
		t.Fatalf("no file: %q %q", line, fn)
	}
	if err := os.WriteFile(filepath.Join(dir, lastCrashFile("test")), []byte(nilPointerTrace), 0o600); err != nil {
		t.Fatal(err)
	}
	// The file of the crash to come is not the last crash.
	if err := os.WriteFile(filepath.Join(dir, crashFile("test")), []byte(concurrentMapTrace), 0o600); err != nil {
		t.Fatal(err)
	}
	line, fn := lastCrashSummary(dir, "test")
	if line != "panic: runtime error: invalid memory address or nil pointer dereference" ||
		fn != "github.com/xtls/xray-core/app/dispatcher.(*DefaultDispatcher).routedDispatch" {
		t.Fatalf("got %q %q", line, fn)
	}

	// A trace of every goroutine can take megabytes: the start is enough.
	big := concurrentMapTrace + strings.Repeat("goroutine 2 [select]:\nmain.wait()\n\t/x.go:1 +0x1\n\n", 1<<16)
	if err := os.WriteFile(filepath.Join(dir, lastCrashFile("test")), []byte(big), 0o600); err != nil {
		t.Fatal(err)
	}
	line, fn = lastCrashSummary(dir, "test")
	if line != "fatal error: concurrent map writes" || fn != "github.com/xtls/xray-core/app/stats.(*Manager).RegisterCounter" {
		t.Fatalf("a big trace: %q %q", line, fn)
	}
}
