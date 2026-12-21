//go:build darwin && !ios

package tunnelend

import (
	"time"

	"golang.org/x/sys/unix"
)

// BootTime is when the Mac last started, or the zero time when it cannot
// say, which counts no end as ended by a restart.
func BootTime() time.Time {
	tv, err := unix.SysctlTimeval("kern.boottime")
	if err != nil {
		return time.Time{}
	}
	return time.Unix(tv.Unix())
}
