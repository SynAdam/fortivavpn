package engine

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"sync/atomic"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	// The WebSocket door below is started from JSON text. The engine
	// itself reads no configuration file and needs no loader.
	_ "github.com/xtls/xray-core/main/json"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// wsDoor is a door over WebSocket: a VLESS server in this process that
// sends everything it carries to target.
func wsDoor(t *testing.T, target string) string {
	t.Helper()
	port := freePort(t)
	cfg := fmt.Sprintf(`{
		"log": {"loglevel": "none"},
		"inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "vless",
			"settings": {"clients": [{"id": %q}], "decryption": "none"},
			"streamSettings": {"network": "ws", "wsSettings": {"path": "/ws"}}}],
		"outbounds": [{"protocol": "freedom", "settings": {"redirect": %q,
			"finalRules": [{"action": "allow"}]}}]
	}`, port, testUUID, target)
	instanceMu.Lock()
	inst, err := core.StartInstance("json", []byte(cfg))
	instanceMu.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { inst.Close() })
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=ws&path=%%2Fws&security=none&encryption=none#test", testUUID, port)
}

// A VLESS door over WebSocket passes every check and every start. With the
// probe asking the site to close its connection, the door closed its
// WebSocket right behind the answer, the core took that normal close for an
// error and dropped the answer, and about one check in five failed with
// "io: read/write on closed pipe" (httpThrough). Real servers showed the
// same.
func TestAVLESSWebSocketDoorPassesEveryCheck(t *testing.T) {
	url, addr, _ := web(t)
	link := wsDoor(t, addr)
	e := testEngine(url)

	failed := 0
	for range 200 {
		if ms, _ := e.RealPingDetail(context.Background(), link)["ms"].(int64); ms < 0 {
			failed++
		}
	}
	if failed > 0 {
		t.Errorf("%d of 200 checks of a working door failed", failed)
	}

	failed = 0
	for range 50 {
		st, err := e.Prepare(config.Request{Link: link})
		if err != nil {
			t.Fatal(err)
		}
		if st.State != Connecting {
			failed++
		}
		e.Disconnect()
	}
	if failed > 0 {
		t.Errorf("%d of 50 starts through a working door failed", failed)
	}
}

// The probe keeps its connection open while it reads the answer, and closes
// it when it is done: a prepared tunnel keeps running, and a probe must not
// leave a connection open in it.
func TestAProbeLeavesNoConnectionOpen(t *testing.T) {
	var asked, open atomic.Int32
	closed := make(chan struct{}, 1)
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Close {
			asked.Add(1)
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	srv.Config.ConnState = func(_ net.Conn, s http.ConnState) {
		switch s {
		case http.StateNew:
			open.Add(1)
		case http.StateClosed, http.StateHijacked:
			if open.Add(-1) == 0 {
				select {
				case closed <- struct{}{}:
				default:
				}
			}
		}
	}
	srv.Start()
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	url := "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204"
	link, closeDoor := door(t, srv.Listener.Addr().String())
	defer closeDoor()

	e := testEngine(url)
	st, err := e.Prepare(config.Request{Link: link})
	if err != nil || st.State != Connecting {
		t.Fatalf("Prepare: %+v %v", st, err)
	}
	defer e.Disconnect()
	if asked.Load() != 0 {
		t.Error("the probe asked the site to close its connection")
	}
	select {
	case <-closed:
	case <-time.After(5 * time.Second):
		t.Fatalf("the probe's connection is still open in the prepared tunnel (%d open)", open.Load())
	}
}
