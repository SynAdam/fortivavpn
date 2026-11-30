package main

import (
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

func TestBlockingAdultContentChangesOnlyTheDefaultResolver(t *testing.T) {
	for _, c := range []struct {
		dns   string
		block bool
		want  []string
	}{
		{"1.1.1.1", false, []string{"1.1.1.1"}},
		{"1.1.1.1", true, []string{"1.1.1.3"}},
		{"", true, []string{"1.1.1.3"}},
		{"9.9.9.9, 1.1.1.1", true, []string{"9.9.9.9", "1.1.1.1"}},
		{"9.9.9.9, 1.1.1.1", false, []string{"9.9.9.9", "1.1.1.1"}},
	} {
		if got := routerDNS(c.dns, c.block); !reflect.DeepEqual(got, c.want) {
			t.Errorf("routerDNS(%q, %v) = %v, want %v", c.dns, c.block, got, c.want)
		}
	}
}

// The hook points the network's lookups (dnsmasq) at the resolvers it is
// told, which must be the ones the tunnel carries.
func TestTheHookIsToldTheResolvers(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the hook is a shell script")
	}
	dir := t.TempDir()
	script, out := filepath.Join(dir, "hook.sh"), filepath.Join(dir, "out")
	if err := os.WriteFile(script, []byte("#!/bin/sh\necho \"$1 $FORTIVA_DNS\" >> "+out+"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	hook := runHook(script, true, []string{"1.1.1.3", "9.9.9.9"}, engine.NewLogSink(nil, false))
	hook("up")
	hook("down")
	got, _ := os.ReadFile(out)
	if want := "up 1.1.1.3,9.9.9.9\ndown 1.1.1.3,9.9.9.9\n"; string(got) != want {
		t.Errorf("the hook got %q, want %q", strings.TrimSpace(string(got)), want)
	}
}
