//go:build windows

package tunnelend

import (
	"time"

	"golang.org/x/sys/windows"
)

// BootTime is when Windows last started. A start with Fast Startup wakes
// the system from hibernation and is not a new start.
func BootTime() time.Time { return time.Now().Add(-windows.DurationSinceBoot()) }
