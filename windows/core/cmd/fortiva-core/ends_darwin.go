//go:build darwin && !ios

package main

import (
	"path/filepath"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/tunnelend"
)

// endsFile is where the daemon keeps the tunnels' ends: beside what MacHost
// keeps, because the app bundle it runs from is signed and read-only.
func endsFile() (string, error) {
	return filepath.Join(filepath.Dir(engine.MacStateFile), tunnelend.File), nil
}
