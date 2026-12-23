//go:build darwin && !ios

package main

import (
	"path/filepath"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/tunnelend"
)

// serviceDir is where the daemon keeps its files: beside what MacHost
// keeps, because the app bundle it runs from is signed and read-only.
func serviceDir() (string, error) {
	return filepath.Dir(engine.MacStateFile), nil
}

// endsFile is where the daemon keeps the tunnels' ends.
func endsFile() (string, error) {
	dir, err := serviceDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, tunnelend.File), nil
}
