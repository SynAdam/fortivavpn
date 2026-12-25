//go:build windows

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"golang.org/x/sys/windows"
	"golang.zx2c4.com/wireguard/windows/tunnel/winipcfg"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// TestWindowsEndToEnd runs the tunnel as the service runs it, on a real
// Windows PC: the Wintun adapter, its routes and everything else a connect
// sets up, through a door in this process that sends what it carries to the
// internet. Then it checks what other programs on the PC get, the way a
// person would see it: pages in curl and in Chrome, IPv6, and where lookups
// go. Last, the door goes away while the tunnel is up, and the service's own
// checks must still read the network around it. It changes the PC's routes
// while it runs, so it runs only where it is asked to, as in the Windows
// e2e workflow of the public copy.
func TestWindowsEndToEnd(t *testing.T) {
	if os.Getenv("FORTIVA_WINDOWS_E2E") != "1" {
		t.Skip("set FORTIVA_WINDOWS_E2E=1 on a Windows PC whose network may be taken over, as an administrator")
	}
	logs := NewLogSink(os.Stderr, false)
	xlog.RegisterHandler(logs)

	gateway, ifIndex := physicalGateway(t)
	t.Logf("the physical network's gateway: %s, interface %d", gateway, ifIndex)
	// A resolver reached over the physical network, as a PC's own resolvers
	// are: a host route through the gateway wins over the tunnel's routes.
	const outside = "8.8.4.4"
	powershell(t, fmt.Sprintf(`New-NetRoute -DestinationPrefix %s/32 -InterfaceIndex %d -NextHop %s -PolicyStore ActiveStore | Out-Null`, outside, ifIndex, gateway))
	t.Cleanup(func() {
		powershell(t, fmt.Sprintf(`Remove-NetRoute -DestinationPrefix %s/32 -Confirm:$false`, outside))
	})
	if got := lookupVia(t, outside); !strings.HasPrefix(got, "answered") {
		t.Fatalf("before connecting, a lookup over the physical network: %q", got)
	}

	// The pages Chrome opens before the tunnel is up. A site that is down, or
	// that refuses this PC, says nothing about the tunnel, so it is left out
	// of the check with the tunnel. At most one is: with fewer pages open,
	// this PC's network or its Chrome is not fit to judge the tunnel by.
	var pages []searchPage
	t.Run("a browser opens the search engines without the tunnel", func(t *testing.T) {
		for _, page := range searchPages {
			if err := chrome(t, page); err != nil {
				t.Logf("Chrome on %s without the tunnel: %v; the check with the tunnel leaves it out", page.url, err)
				continue
			}
			pages = append(pages, page)
		}
		if len(pages) < len(searchPages)-1 {
			t.Errorf("before connecting, Chrome opened %d of %d pages, want at least %d", len(pages), len(searchPages), len(searchPages)-1)
		}
	})

	link, closeDoor := internetDoor(t)
	var doorOnce sync.Once
	stopDoor := func() { doorOnce.Do(closeDoor) }
	defer stopDoor()

	binder, err := NewBinder(nil)
	if err != nil {
		t.Fatal(err)
	}
	e := New(Options{
		Capture: true,
		Resolve: func(ctx context.Context, host string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		},
		Binder: binder,
		Guard:  SystemGuard(),
		Logs:   logs,
	})
	defer e.Disconnect()

	connect := func() {
		t.Helper()
		st, err := e.Connect(config.Request{Link: link})
		if err != nil {
			t.Fatal(err)
		}
		if st = settle(t, e, st.Seq); st.State != Connected {
			t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
		}
	}
	connect()
	up := time.Now()
	// Windows may still hold the names Chrome looked up before the tunnel.
	// The checks below must look them up through it.
	powershell(t, `Clear-DnsClientCache`)
	t.Log(powershell(t, `Get-NetIPAddress -InterfaceAlias Fortiva | Format-Table IPAddress, PrefixLength -AutoSize | Out-String
Get-NetRoute -InterfaceAlias Fortiva | Format-Table DestinationPrefix, NextHop, RouteMetric -AutoSize | Out-String
Get-DnsClientServerAddress | Where-Object ServerAddresses | Format-Table InterfaceAlias, AddressFamily, ServerAddresses -AutoSize | Out-String
'The order Windows gives a program the addresses of www.google.com in:'
[System.Net.Dns]::GetHostAddresses('www.google.com') | ForEach-Object { $_.ToString() }`))
	e.TunnelStats() // restart the counters

	t.Run("pages load through the tunnel", func(t *testing.T) {
		for _, url := range []string{"https://www.google.com/", "https://www.bing.com/"} {
			out, err := curl(t, "-sS", "-o", "NUL", "-w", "%{http_code} %{remote_ip}", url)
			t.Logf("curl %s: %s %v", url, out, err)
			if err != nil || !strings.HasPrefix(out, "200 ") {
				t.Errorf("%s: %q, %v; want HTTP 200", url, out, err)
			}
			if ip, err := netip.ParseAddr(strings.TrimPrefix(out, "200 ")); err == nil && !ip.Is4() {
				t.Errorf("%s went over %s; with the tunnel up a program should end up on IPv4", url, ip)
			}
		}
		if down, _ := e.TunnelStats()["bytes_down"].(int64); down < 10_000 {
			t.Errorf("the tunnel counted %d bytes down; the pages did not go through it", down)
		}
	})

	ipv6Refused := func(t *testing.T) {
		// Any IPv6 address on the internet: the tunnel's routes send it all
		// to the adapter, and the doors carry no IPv6. From another program
		// than this one, which the filters let through as the service.
		out := strings.TrimSpace(powershell(t, `$c = [System.Net.Sockets.TcpClient]::new([System.Net.Sockets.AddressFamily]::InterNetworkV6)
$w = [Diagnostics.Stopwatch]::StartNew()
try {
  if ($c.ConnectAsync('2606:4700:4700::1111', 443).Wait(5000)) { "connected $($w.ElapsedMilliseconds)" } else { "waiting $($w.ElapsedMilliseconds)" }
} catch {
  $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
  "refused $($w.ElapsedMilliseconds) $($e.SocketErrorCode)"
} finally { $c.Dispose() }`))
		t.Logf("a TCP connection over IPv6: %s", out)
		var verdict string
		var ms int
		fmt.Sscanf(out, "%s %d", &verdict, &ms)
		switch {
		case verdict == "connected":
			t.Errorf("a TCP connection over IPv6 was accepted (%s); it must be refused, or a browser that tries IPv6 first gets no page and no reason to try IPv4", out)
		case verdict != "refused":
			t.Errorf("a TCP connection over IPv6: %q; it must be refused", out)
		case ms > 3000:
			t.Errorf("refusing IPv6 took %d ms; it must be at once, so a program falls back to IPv4 without waiting", ms)
		}
		out, err := curl(t, "-6", "-sS", "-o", "NUL", "-w", "%{http_code}", "http://[2606:4700:4700::1111]/")
		t.Logf("curl -6: %q %v", out, err)
		if err == nil && out != "000" {
			t.Errorf("curl over IPv6 got an answer, HTTP %s, from inside the PC; it must fail to connect", out)
		}
	}
	t.Run("IPv6 is refused at once", ipv6Refused)

	t.Run("lookups go only through the tunnel", func(t *testing.T) {
		t.Log(powershell(t, `Find-NetRoute -RemoteIPAddress `+outside+` | Select-Object -Last 1 | Format-List InterfaceAlias, DestinationPrefix, NextHop | Out-String`))
		if got := lookupVia(t, outside); !strings.HasPrefix(got, "failed") {
			t.Errorf("a lookup over the physical network: %q; it must be refused while the tunnel is up", got)
		}
		// Only lookups: the rest goes over the physical network as before.
		if out, err := curl(t, "-sS", "-o", "NUL", "-w", "%{http_code}", "https://"+outside+"/"); err != nil || out == "000" {
			t.Errorf("HTTPS over the physical network: %q, %v; only lookups are refused", out, err)
		}
		if !loopbackLookupArrives(t) {
			t.Error("a lookup to a resolver on this PC did not arrive")
		}
		// The tunnel's resolver is reached through the door here, whose UDP
		// to the internet is a socket of the kind the binder once left
		// unbound: this lookup also checks that it no longer loops.
		out := powershell(t, `Clear-DnsClientCache
(Resolve-DnsName -Name www.wikipedia.org -Type A -DnsOnly -ErrorAction Stop | Where-Object IPAddress | Select-Object -First 1).IPAddress`)
		if _, err := netip.ParseAddr(strings.TrimSpace(out)); err != nil {
			t.Errorf("Windows could not look a name up with the tunnel up: %q", out)
		}
	})

	t.Run("a browser opens the search engines", func(t *testing.T) {
		if len(pages) == 0 {
			t.Skip("Chrome opened no page before the tunnel was up")
		}
		// curl has looked these names up. Chrome must look them up itself.
		powershell(t, `Clear-DnsClientCache`)
		for i, page := range pages {
			if i == len(pages)-1 {
				// Traffic that loops through the tunnel took 9 seconds to
				// use up the sockets, so the last page waits until the
				// tunnel has been up for 30.
				time.Sleep(time.Until(up.Add(30 * time.Second)))
			}
			if err := chrome(t, page); err != nil {
				t.Errorf("Chrome on %s: %v", page.url, err)
			}
		}
	})

	// Two connects at once, as the app's recovery can send them: the first is
	// replaced, and only one tunnel takes the adapter.
	if _, err := e.Connect(config.Request{Link: link}); err != nil {
		t.Fatal(err)
	}
	connect()
	t.Run("a second connect refuses IPv6 too", ipv6Refused)

	// The door stops answering, as a server that went away does: the tunnel
	// is up and carries nothing. The service's door checks and the app's
	// control fetch it makes (Reach) go around it, their lookups too, while
	// every other program's lookups still go only into it.
	stopDoor()
	t.Run("with the tunnel carrying nothing, the service's checks go around it", func(t *testing.T) {
		if out, err := curl(t, "-sS", "-o", "NUL", "-w", "%{http_code}", "https://www.google.com/"); err == nil && out != "000" {
			t.Fatalf("with the door gone, curl still got HTTP %s; the tunnel is not the dead one this needs", out)
		}
		t.Logf("the physical network's resolvers the service asks: %d", len(binder.(networkResolvers).Resolvers()))
		// Windows keeps the names the pages above looked up. Without them,
		// a lookup that went into the tunnel fails here.
		powershell(t, `Clear-DnsClientCache`)
		ctx := context.Background()

		// The app's control fetch, to its sites abroad, by name.
		out, err := e.Reach(ctx, ReachRequest{URLs: []string{"http://connectivitycheck.gstatic.com/generate_204", "http://cp.cloudflare.com/generate_204"}, Answer: "204"})
		t.Logf("reach: %v %v", out, err)
		if err != nil || out["ok"] != true {
			t.Errorf("the control fetch did not get around the tunnel: %v %v", out, err)
		}

		// A check of a door named by a host. The host is a web server, not a
		// door, so the check fails at the door's protocol; the plain
		// connection beside it shows the name was looked up and connected to
		// around the tunnel.
		detail := e.RealPingDetail(ctx, "vless://"+testUUID+"@www.google.com:443?type=tcp&security=tls&sni=www.google.com&encryption=none#web")
		t.Logf("a check of a host that is no door: tcp %v in %v ms, %v", detail["tcp"], detail["tcpMs"], detail["error"])
		if detail["tcp"] != "ok" {
			t.Errorf("the check's lookup or connection went into the tunnel: %v", detail)
		}

		// Every other program still looks names up only through the tunnel,
		// which answers nothing now.
		if got := lookupVia(t, outside); !strings.HasPrefix(got, "failed") {
			t.Errorf("a lookup over the physical network: %q; it must stay refused while the tunnel is up", got)
		}
		got := strings.TrimSpace(powershell(t, `Clear-DnsClientCache
try {
  $r = Resolve-DnsName -Name www.wikipedia.org -Type A -DnsOnly -QuickTimeout -ErrorAction Stop
  'answered ' + ($r | Where-Object IPAddress | Select-Object -First 1).IPAddress
} catch { 'failed ' + $_.Exception.Message }`))
		t.Logf("a lookup by another program: %s", got)
		if !strings.HasPrefix(got, "failed") {
			t.Errorf("another program's lookup was answered while the tunnel carries nothing: %q; it went around the tunnel", got)
		}
	})

	e.Disconnect()
	t.Run("a disconnect takes everything back", func(t *testing.T) {
		if _, err := net.InterfaceByName(config.Adapter.Name); err == nil {
			t.Error("the adapter is still there")
		}
		if got := lookupVia(t, outside); !strings.HasPrefix(got, "answered") {
			t.Errorf("a lookup over the physical network after the disconnect: %q", got)
		}
		out, err := curl(t, "-sS", "-o", "NUL", "-w", "%{http_code}", "https://www.google.com/")
		if err != nil || out != "200" {
			t.Errorf("without the tunnel: %q, %v; want HTTP 200", out, err)
		}
	})
}

// internetDoor is a VLESS server in this process that sends what it carries
// to the internet, as a Fortiva server does.
func internetDoor(t *testing.T) (link string, closeDoor func()) {
	t.Helper()
	port := freePort(t)
	inst, err := startInstance(&xray.Config{
		Inbounds: []xray.Inbound{{
			Tag: "door", Protocol: "vless", Listen: "127.0.0.1", Port: port,
			Settings: map[string]any{"clients": []any{map[string]any{"id": testUUID}}, "decryption": "none"},
		}},
		Outbounds: []xray.Outbound{{Tag: "out", Protocol: "freedom", Settings: map[string]any{}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	link = fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#e2e", testUUID, port)
	return link, func() { _ = inst.Close() }
}

// physicalGateway is the next hop of the default route the PC uses, which
// is on the local network, and the index of its interface.
func physicalGateway(t *testing.T) (netip.Addr, uint32) {
	t.Helper()
	luid, index := defaultInterface(windows.AF_INET)
	routes, err := winipcfg.GetIPForwardTable2(windows.AF_INET)
	if err != nil {
		t.Fatal(err)
	}
	for i := range routes {
		r := &routes[i]
		if r.DestinationPrefix.PrefixLength == 0 && r.InterfaceLUID == luid {
			if hop := r.NextHop.Addr(); hop.IsValid() && !hop.IsUnspecified() {
				return hop, index
			}
		}
	}
	t.Fatal("no default route with a gateway")
	return netip.Addr{}, 0
}

// lookupVia asks server for a name from another program than this one,
// which the filters let through as the service: "answered" and an address,
// or "failed" and why.
func lookupVia(t *testing.T, server string) string {
	t.Helper()
	return strings.TrimSpace(powershell(t, fmt.Sprintf(`try {
  $r = Resolve-DnsName -Name example.com -Type A -Server %s -DnsOnly -QuickTimeout -ErrorAction Stop
  'answered ' + ($r | Where-Object IPAddress | Select-Object -First 1).IPAddress
} catch { 'failed ' + $_.Exception.Message }`, server)))
}

// loopbackLookupArrives sends a datagram to port 53 on 127.0.0.1 from
// another program and reports whether this process received it.
func loopbackLookupArrives(t *testing.T) bool {
	t.Helper()
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 53})
	if err != nil {
		t.Logf("listen on 127.0.0.1:53: %v", err)
		return false
	}
	defer conn.Close()
	powershell(t, `$u = [System.Net.Sockets.UdpClient]::new(); try { [void]$u.Send([byte[]]::new(12), 12, '127.0.0.1', 53) } finally { $u.Dispose() }`)
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	_, _, err = conn.ReadFromUDP(make([]byte, 64))
	return err == nil
}

func curl(t *testing.T, args ...string) (string, error) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	args = append([]string{"--max-time", "20"}, args...)
	out, err := exec.CommandContext(ctx, "curl.exe", args...).Output()
	return strings.TrimSpace(string(out)), err
}

func powershell(t *testing.T, script string) string {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script).CombinedOutput()
	if err != nil {
		t.Logf("powershell: %v", err)
	}
	return string(out)
}

// searchPage is a page Chrome opens, and a word its title holds.
type searchPage struct{ url, title string }

// searchPages are the pages a browser must open with the tunnel up. Each
// site writes its name in its title with a capital letter, and so does the
// consent page Google shows first in Europe. The title of Chrome's own error
// page is the bare host name, such as www.yahoo.com, so an error page is
// never taken for the site. Yahoo's consent page in Europe has another title
// ("Your privacy choices"), so a PC there leaves Yahoo out.
var searchPages = []searchPage{
	{"https://www.google.com/", "Google"},
	{"https://www.bing.com/", "Bing"},
	{"https://www.yahoo.com/", "Yahoo"},
}

// chrome opens page in a headless Chrome with a new profile, and with
// scripts, QUIC and Chrome's own lookups as a person has them. The page is
// open once the title of its tab holds page.title. The title is at the start
// of the site's own document, which came over TLS, so Chrome looked the site
// up and reached it. The rest of the page is not waited for: Yahoo's opens
// hundreds of connections for ads, which took from 8 seconds to over a
// minute.
//
// Chrome loads an error page again by itself, which --disable-auto-reload
// turns off, so the first error counts. In the fault this check is for, only
// some lookups failed, and a page tried again for a minute could open in the
// end and hide it.
//
// The test runs as an administrator. Without --do-not-de-elevate, Chrome on a
// PC with UAC starts itself again as another process, which the test could
// not end.
func chrome(t *testing.T, page searchPage) error {
	t.Helper()
	exe := filepath.Join(os.Getenv("ProgramFiles"), `Google\Chrome\Application\chrome.exe`)
	if _, err := os.Stat(exe); err != nil {
		t.Skipf("no Chrome on this PC: %v", err)
	}
	// Not t.TempDir, which fails the test when Windows still holds a file of
	// a process that has just ended.
	profile, err := os.MkdirTemp("", "fortiva-e2e-chrome")
	if err != nil {
		return err
	}
	// Port 0 lets Chrome pick a free port for DevTools (tabTitle).
	cmd := exec.Command(exe,
		"--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
		"--disable-auto-reload", "--do-not-de-elevate",
		"--user-data-dir="+profile, "--remote-debugging-port=0", page.url)
	if err := cmd.Start(); err != nil {
		_ = os.RemoveAll(profile)
		return fmt.Errorf("Chrome did not start: %w", err)
	}
	var exit error
	ended := make(chan struct{})
	go func() {
		exit = cmd.Wait()
		close(ended)
	}()
	defer closeChrome(t, cmd, ended, profile)

	const limit = 60 * time.Second
	start := time.Now()
	for {
		title, err := tabTitle(profile)
		took := time.Since(start).Round(time.Millisecond)
		if err == nil && strings.Contains(title, page.title) {
			t.Logf("Chrome opened %s in %v: %q", page.url, took, title)
			return nil
		}
		if took >= limit {
			if err != nil {
				return fmt.Errorf("no title after %v: %w", took, err)
			}
			return fmt.Errorf("not open after %v: the tab's title is %q, want one with %q", took, title, page.title)
		}
		select {
		case <-ended:
			return fmt.Errorf("Chrome ended by itself after %v: %v", took, exit)
		case <-time.After(200 * time.Millisecond):
		}
	}
}

// tabTitle returns the title of the site's tab in the Chrome that runs on
// profile. A tab on one of Chrome's own pages (chrome://) is not the site's.
// Chrome writes the port DevTools listens on to a file in the profile once
// it is open, and lists its tabs on that port. The tunnel's filters allow
// this: it is loopback, and this process has the service's own rule.
func tabTitle(profile string) (string, error) {
	file, err := os.ReadFile(filepath.Join(profile, "DevToolsActivePort"))
	if err != nil {
		return "", fmt.Errorf("Chrome has not opened its DevTools port: %w", err)
	}
	port, _, _ := strings.Cut(string(file), "\n")
	client := http.Client{Timeout: 5 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + strings.TrimSpace(port) + "/json/list")
	if err != nil {
		return "", fmt.Errorf("Chrome's DevTools port does not answer: %w", err)
	}
	defer resp.Body.Close()
	var targets []struct{ Type, URL, Title string }
	if err := json.NewDecoder(resp.Body).Decode(&targets); err != nil {
		return "", fmt.Errorf("Chrome's list of tabs could not be read: %w", err)
	}
	for _, target := range targets {
		if target.Type == "page" && strings.HasPrefix(target.URL, "https://") {
			return target.Title, nil
		}
	}
	return "", errors.New("Chrome has no tab on the site yet")
}

// closeChrome ends Chrome with every process it started (/T), so that none
// keeps loading the page, and removes its profile. A profile Windows does
// not let go of is only logged, because it says nothing about the tunnel.
func closeChrome(t *testing.T, cmd *exec.Cmd, ended <-chan struct{}, profile string) {
	t.Helper()
	select {
	case <-ended:
	default:
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, "taskkill.exe", "/T", "/F", "/PID", strconv.Itoa(cmd.Process.Pid)).CombinedOutput()
		if err != nil {
			t.Logf("taskkill: %v: %s", err, out)
		}
		_ = cmd.Process.Kill() // when taskkill could not
		<-ended
	}
	var err error
	for range 20 {
		if err = os.RemoveAll(profile); err == nil {
			return
		}
		time.Sleep(250 * time.Millisecond)
	}
	t.Logf("Chrome's profile is still there: %v", err)
}
