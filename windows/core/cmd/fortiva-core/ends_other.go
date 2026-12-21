//go:build !darwin || ios

package main

import (
	"os"
	"path/filepath"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/tunnelend"
)

// endsFile is where the service keeps the tunnels' ends: next to its
// executable, in the app's folder under Program Files, which only
// administrators and SYSTEM can change. The uninstaller removes it
// (windows/installer/fortiva.iss).
func endsFile() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	return filepath.Join(filepath.Dir(exe), tunnelend.File), nil
}
