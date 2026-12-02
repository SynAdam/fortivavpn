package engine

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"sync"
	"time"

	applog "github.com/xtls/xray-core/app/log"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/serial"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf"
	confserial "github.com/xtls/xray-core/infra/conf/serial"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

var logAppType = serial.ToTypedMessage(&applog.Config{}).Type

// instanceMu makes instances start one at a time. Each one writes the
// core's process-wide dialer tables as it starts (internet.InitSystemDialer),
// and parallel door checks start several at once. Nothing reads what those
// writes hold (see the config package), but two of them at once are still
// a data race.
var instanceMu sync.Mutex

// startInstance builds cfg the way the core's own loader does, refusing any
// field it does not know, and starts it. The log module is left out: see
// LogSink for why.
func startInstance(cfg *xray.Config) (*core.Instance, error) {
	raw, err := json.Marshal(cfg)
	if err != nil {
		return nil, err
	}
	parsed, err := confserial.DecodeJSONConfigStrict(bytes.NewReader(raw))
	if err != nil {
		return nil, fmt.Errorf("configuration: %w", err)
	}
	built, err := parsed.Build()
	if err != nil {
		return nil, fmt.Errorf("configuration: %w", err)
	}
	stripLogApp(built)

	instanceMu.Lock()
	defer instanceMu.Unlock()
	inst, err := core.New(built)
	if err != nil {
		return nil, fmt.Errorf("core: %w", err)
	}
	if err := inst.Start(); err != nil {
		_ = inst.Close()
		return nil, fmt.Errorf("core: %w", err)
	}
	return inst, nil
}

func stripLogApp(c *core.Config) {
	apps := c.App[:0]
	for _, app := range c.App {
		if app.Type != logAppType {
			apps = append(apps, app)
		}
	}
	c.App = apps
}

// addInbound adds an inbound to a running instance. For the TUN inbound this
// is the moment the adapter appears and the routes move to it.
func addInbound(inst *core.Instance, in xray.Inbound) error {
	built, err := inboundConfig(in)
	if err != nil {
		return err
	}
	return core.AddInboundHandler(inst, built)
}

// inboundConfig builds in the way the core's own loader does, refusing any
// field it does not know.
func inboundConfig(in xray.Inbound) (*core.InboundHandlerConfig, error) {
	raw, err := json.Marshal(in)
	if err != nil {
		return nil, err
	}
	var detour conf.InboundDetourConfig
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&detour); err != nil {
		return nil, fmt.Errorf("inbound: %w", err)
	}
	built, err := detour.Build()
	if err != nil {
		return nil, fmt.Errorf("inbound: %w", err)
	}
	return built, nil
}

// httpThrough returns a client whose every connection goes through inst's
// routing, which for anything but Iranian and private addresses is its
// "proxy" outbound.
//
// Keep-alive stays on, as in Android's door check (CheckDoorTimed). With it
// off, the request says "Connection: close", so the test site closes its
// connection right after the answer, and the door closes its WebSocket
// behind it. The core reads that normal close as an error
// (transport/internet/websocket/connection.go), and the VLESS outbound then
// ends with one, which drops the part of the answer the client had not read
// yet. A VLESS door over WebSocket failed about one check in five that way
// (TestAVLESSWebSocketDoorPassesEveryCheck). The caller closes the idle
// connection when it is done (probe).
func httpThrough(inst *core.Instance, timeout time.Duration) *http.Client {
	return &http.Client{
		Timeout: timeout,
		Transport: &http.Transport{
			TLSHandshakeTimeout:   timeout,
			ResponseHeaderTimeout: timeout,
			DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
				dest, err := xnet.ParseDestination(network + ":" + addr)
				if err != nil {
					return nil, err
				}
				return core.Dial(ctx, inst, dest)
			},
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

// probe fetches url through inst and returns how long it took. Only 204 and
// 200 count: a captive portal or a filter page answers too, with something
// else.
func probe(ctx context.Context, inst *core.Instance, url string, timeout time.Duration) (time.Duration, error) {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return 0, err
	}
	client := httpThrough(inst, timeout)
	// The connection stays open after the answer (see httpThrough); this
	// closes it, so no probe leaves one behind in a tunnel that keeps
	// running.
	defer client.CloseIdleConnections()
	start := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return 0, err
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent && resp.StatusCode != http.StatusOK {
		return 0, fmt.Errorf("probe answered HTTP %d", resp.StatusCode)
	}
	return time.Since(start), nil
}

// verify checks that traffic flows through inst before the PC's traffic is
// handed to it, as Android does with its proxy-only start: a door can accept
// the connection and still forward nothing. Each URL gets one try.
func verify(ctx context.Context, inst *core.Instance, urls []string, timeout time.Duration) (time.Duration, error) {
	var errs []error
	for _, url := range urls {
		took, err := probe(ctx, inst, url, timeout)
		if err == nil {
			return took, nil
		}
		errs = append(errs, err)
		if ctx.Err() != nil {
			break
		}
	}
	return 0, errors.Join(errs...)
}
