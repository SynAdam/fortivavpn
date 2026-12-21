//go:build !windows && (!darwin || ios)

package tunnelend

import "time"

// BootTime is the zero time where the core is only developed: no end counts
// as ended by a restart.
func BootTime() time.Time { return time.Time{} }
