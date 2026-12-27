package fortivacore

// The short summary of a crash: the trace's first line and the function the
// crashed goroutine stopped in, about 200 bytes. KeepCrash gives it to the
// app beside the crash flag, and the app sends it only while the backend's
// crash_summary switch is on (#627). The trace itself stays on the phone.
//
// A copy of engine.CrashSummary in windows/core/internal/engine
// (crash_summary.go), which the iOS, Windows and macOS cores and the router
// use, with the same test vectors (crash_summary_test.go), so the summary
// leaves out the same things on every platform. This module cannot import
// windows/core/internal. Change both copies together.

import (
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"unicode"
)

// crashSummaryMax is the most characters each part of a summary keeps.
const crashSummaryMax = 120

// crashReadMax is how much of a trace lastCrashSummary reads. The first
// line and the crashed goroutine come first, and a trace of every
// goroutine can take megabytes.
const crashReadMax = 64 << 10

// crashRemoved stands for each part crashSummary takes out of the line.
const crashRemoved = "<removed>"

// crashRemovals are what crashSummary takes out of the line, in this
// order: anything that can name a site, an address, a door or the person.
// The address and host patterns are LogPrivacy's on Android
// (android/app/src/main/java/com/vpn/fortivavpn/handler/LogPrivacy.kt),
// which leaves out a whole log line where this takes out the part.
var crashRemovals = []struct {
	re   *regexp.Regexp
	with string
	// keep says a match stays as it is. Nil keeps none.
	keep func(match string) bool
}{
	// A file's path, which can hold the person's account name, and a
	// name can hold spaces. A path in double quotes, as %q writes it,
	// goes to its closing quote, and a link in them goes the same way.
	// Any other path goes to the ": " in front of the error, else to the
	// end of the line: a drive's (C:\ or C:/), a share's (\\), a file:
	// link, one in the folder of the accounts, or one that starts with
	// /, \, ~, ./ or ../, right after a colon too. The slashes of a link
	// are not one. These come before links, which stop at a space.
	{regexp.MustCompile(`(?i)"(?:[a-z][a-z0-9+.-]*:[\\/]|\\\\|~?/)(?:[^"\\]|\\.)*"`), `"` + crashRemoved + `"`, nil},
	{regexp.MustCompile(`(?i)(?:\b(?:[a-z]|file):[\\/]|\\\\|\b(?:users|home)[\\/]|(^|[^\p{L}\p{N}_.~/\\])(?:~[^\s:/\\]*|\.{1,2})?[\\/][^\s/\\]).*?(:\s|$)`), "${1}" + crashRemoved + "${2}", nil},
	// A URL or a link, a door's included, to the next space.
	{regexp.MustCompile(`(?i)\b[a-z][a-z0-9+.-]*://\S*`), crashRemoved, nil},
	// A word with percent codes, such as a link or an email address
	// inside another link.
	{regexp.MustCompile(`(?i)\S*%[0-9a-f]{2}\S*`), crashRemoved, nil},
	// An email address, or a user in front of a host.
	{regexp.MustCompile(`[^\s@]+@\S+`), crashRemoved, nil},
	// A UUID, such as a door's user id, with or without its hyphens. A
	// longer run of such digits, such as a key, goes whole.
	{regexp.MustCompile(`(?i)[0-9a-f]{8}(?:-?[0-9a-f]{4}){3}-?[0-9a-f]{12,}`), crashRemoved, nil},
	// An IPv6 address in brackets, with its zone and port.
	{regexp.MustCompile(`\[[0-9A-Fa-f]*:[0-9A-Fa-f]*:[0-9A-Fa-f:.]*(?:%[^\]\s]*)?\](?::\d{1,5})?`), crashRemoved, nil},
	// An IPv4 address with its port and what follows a slash. Before
	// IPv6, so the IPv4 end of an address such as ::ffff:192.0.2.1 goes
	// whole.
	{regexp.MustCompile(`(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?:/\S*)?`), crashRemoved, nil},
	// An IPv6 address: five groups or more, so a clock time never
	// matches, or any with "::".
	{regexp.MustCompile(`(?i)(?:[0-9a-f]{1,4}:){4,7}[0-9a-f]{1,4}(?:%[\w.-]+)?`), crashRemoved, nil},
	{regexp.MustCompile(`(?i)(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?:%[\w.-]+)?`), crashRemoved, nil},
	// A link with no scheme: a host name with a path after it. A Go
	// package's name has the same form and keeps its path.
	{regexp.MustCompile(`(?:[\p{L}\p{N}](?:[\p{L}\p{N}]|-+[\p{L}\p{N}])*\.)+\p{L}(?:[\p{L}\p{N}]|-+[\p{L}\p{N}])+(?::\d{1,5})?/\S*`), crashRemoved, goPackage},
	// A host name with its port. The last label starts with a letter and
	// has two characters or more. A Go name such as net.OpError has the
	// same form and goes too.
	{regexp.MustCompile(`(?:[\p{L}\p{N}](?:[\p{L}\p{N}]|-+[\p{L}\p{N}])*\.)+\p{L}(?:[\p{L}\p{N}]|-+[\p{L}\p{N}])+(?::\d{1,5})?`), crashRemoved, nil},
	// What is left of a link with a query when its host is out.
	{regexp.MustCompile(crashRemoved + `/[^\s?]*\?\S*`), crashRemoved, nil},
	// A name of one label that a resolver was asked for.
	{regexp.MustCompile(`(\blookup )[^\s:]+`), "${1}" + crashRemoved, nil},
	// A port with nothing in front of it, as in "listen tcp :1080".
	{regexp.MustCompile(`(^|[\s(=,]):\d{1,5}\b`), "${1}", nil},
}

// crashModules are the hosts a Go module of the core can start with. A path
// after one names a package, and says nothing about the person.
var crashModules = []string{
	"github.com/",
	"go.opentelemetry.io/",
	"go.uber.org/",
	"go4.org/",
	"golang.org/",
	"golang.zx2c4.com/",
	"google.golang.org/",
	"gopkg.in/",
	"gvisor.dev/",
	"h12.io/",
	"layeh.com/",
	"lukechampine.com/",
}

// goPackage says a host name with a path is a package of one of crashModules.
func goPackage(link string) bool {
	for _, m := range crashModules {
		if len(link) > len(m) && strings.EqualFold(link[:len(m)], m) {
			return true
		}
	}
	return false
}

var (
	// runningGoroutine is the head of the goroutine that crashed:
	// "goroutine 7 [running]:", with "gp=... m=..." when the runtime
	// prints every goroutine, and ", locked to thread" for one that is.
	runningGoroutine = regexp.MustCompile(`^goroutine \d+ (?:.* )?\[running\b[^\]]*\]:$`)
	// goSymbol is a function as a trace names it: the package's path,
	// then the type and the function, closures (func1), method values
	// (-fm) and type arguments ([...]) included. The last element of the
	// path has its dots written %2e.
	goSymbol = regexp.MustCompile(`^(?:[\p{L}\p{N}_.~%+-]+/)*[\p{L}\p{N}_~%+-]+(?:\.{1,2}(?:\(\*?[\p{L}\p{N}_%]+(?:\[\.\.\.\])?\)|[\p{L}\p{N}_$%-]+(?:\[\.\.\.\])?))+$`)
)

// crashSummary is the short summary of a crash's trace.
//
// line is the first line that starts with "panic:" or "fatal error:", else
// the first line that is not empty, with every URL, email address, file
// path, UUID, IPv4 and IPv6 address, host name and port taken out, at most
// 120 characters. A path goes with all that follows it up to the ": " in
// front of the error, or to the end of the line, because a folder's name
// can hold spaces. When the trace ends inside that line, its last word may
// be the start of an address, so it goes too.
//
// fn is the function the crashed goroutine (the "goroutine N [running]:"
// block) stopped in: its first frame outside the runtime, or its first
// frame when all are the runtime's. It is the name alone, without the
// arguments, the file or the offset, and only when it has the form of a Go
// function; a longer one keeps its last 120 characters. Empty when no
// goroutine was running, as when all of them were asleep, or when the
// trace ends before the frame's name does.
func crashSummary(trace string) (line, fn string) {
	lines := strings.Split(trace, "\n")
	pick := -1
	for i, l := range lines {
		t := strings.TrimSpace(l)
		if strings.HasPrefix(t, "panic:") || strings.HasPrefix(t, "fatal error:") {
			pick = i
			break
		}
		if pick < 0 && t != "" {
			pick = i
		}
	}
	if pick >= 0 {
		cut := pick == len(lines)-1 && !strings.HasSuffix(trace, "\n")
		line = crashLine(lines[pick], cut)
	}
	return line, crashFunc(lines)
}

// crashLine is one line of a trace with what crashSummary takes out taken
// out. cut says the trace ended inside it.
func crashLine(l string, cut bool) string {
	l = strings.Map(func(r rune) rune {
		if r == unicode.ReplacementChar || unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
			return ' '
		}
		return r
	}, strings.ToValidUTF8(l, " "))
	if cut {
		l = strings.TrimRightFunc(l, unicode.IsSpace)
		if i := strings.LastIndexFunc(l, unicode.IsSpace); i >= 0 {
			l = l[:i]
		} else {
			l = ""
		}
	}
	for _, r := range crashRemovals {
		if r.keep == nil {
			l = r.re.ReplaceAllString(l, r.with)
			continue
		}
		l = r.re.ReplaceAllStringFunc(l, func(m string) string {
			if r.keep(m) {
				return m
			}
			return r.with
		})
	}
	l = strings.Join(strings.Fields(l), " ")
	if r := []rune(l); len(r) > crashSummaryMax {
		l = string(r[:crashSummaryMax])
	}
	return l
}

// crashFunc is crashSummary's fn from a trace's lines.
func crashFunc(lines []string) string {
	start := -1
	for i, l := range lines {
		if runningGoroutine.MatchString(strings.TrimSpace(l)) {
			start = i + 1
			break
		}
	}
	if start < 0 {
		return ""
	}
	first := ""
	for _, l := range lines[start:] {
		l = strings.TrimRight(l, "\r")
		if strings.TrimSpace(l) == "" || strings.HasPrefix(l, "created by ") {
			break
		}
		if l[0] == '\t' || l[0] == ' ' {
			// The file and line of the frame above.
			continue
		}
		sym, ok := frameFunc(l)
		if !ok {
			// The trace ends inside the name, or this is no frame.
			break
		}
		if runtimeFrame(sym) {
			if first == "" && goSymbol.MatchString(sym) {
				first = sym
			}
			continue
		}
		if !goSymbol.MatchString(sym) {
			return ""
		}
		return lastRunes(sym, crashSummaryMax)
	}
	return lastRunes(first, crashSummaryMax)
}

// frameFunc is the function's name in a frame's line, the part before its
// arguments: "pkg.(*T).F(0x1, ...)" gives "pkg.(*T).F". The arguments
// start at the first "(" that does not follow a dot, as the receiver's
// does. ok is false when there is none.
func frameFunc(l string) (string, bool) {
	for i := 1; i < len(l); i++ {
		if l[i] == '(' && l[i-1] != '.' {
			return l[:i], true
		}
	}
	return "", false
}

// runtimeFrame says sym is the Go runtime's own, as are the frames of a
// panic and of a fatal error above the function that caused it.
func runtimeFrame(sym string) bool {
	return sym == "panic" ||
		strings.HasPrefix(sym, "runtime.") ||
		strings.HasPrefix(sym, "runtime/") ||
		strings.HasPrefix(sym, "internal/runtime/")
}

// lastRunes is the last n characters of s.
func lastRunes(s string, n int) string {
	if r := []rune(s); len(r) > n {
		return string(r[len(r)-n:])
	}
	return s
}

// lastCrashSummary is the crashSummary of the trace crashOutput keeps as
// process's last crash in dir, read up to its first 64 KiB. Both are empty
// when there is no such file.
func lastCrashSummary(dir, process string) (line, fn string) {
	f, err := os.Open(filepath.Join(dir, lastCrashFile(process)))
	if err != nil {
		return "", ""
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, crashReadMax))
	if err != nil {
		return "", ""
	}
	return crashSummary(string(b))
}
