//go:build !darwin || ios

package main

import (
	"os"
	"path/filepath"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/tunnelend"
)

// serviceDir is where the service keeps its files: next to its
// executable, in the app's folder under Program Files, which only
// administrators and SYSTEM can change. The uninstaller removes them
// (windows/installer/fortiva.iss).
func serviceDir() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	return filepath.Dir(exe), nil
}

// endsFile is where the service keeps the tunnels' ends.
func endsFile() (string, error) {
	dir, err := serviceDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, tunnelend.File), nil
}
