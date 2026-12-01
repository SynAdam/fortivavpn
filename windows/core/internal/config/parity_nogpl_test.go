//go:build fortiva_nogpl

package config

import (
	"strings"
	"testing"
)

// leftOutOfThisBuild is true for the inputs the iOS build cannot carry:
// links with a Shadowsocks 2022 method, whose code is GPL-3.0 and is left
// out of the iOS core (ios/core/patches, LICENSING.md). The comparison
// with Android skips them, and TestIOSBuildRefusesWhatItLeavesOut checks
// that the iOS build refuses each one, so the list cannot hide anything
// else.
func leftOutOfThisBuild(in parityInput) bool {
	for _, l := range append([]string{in.Link}, in.Alternates...) {
		if strings.Contains(l, "2022-blake3-") {
			return true
		}
	}
	return false
}

func TestIOSBuildRefusesWhatItLeavesOut(t *testing.T) {
	d := loadParity(t)
	if len(d.iosLeftOut) == 0 {
		t.Fatal("no input is left out of the iOS build; remove leftOutOfThisBuild's list")
	}
	for _, in := range d.iosLeftOut {
		if _, err := buildLikeTheService(in); err == nil {
			t.Errorf("%s: the iOS build builds a door it should leave out", in.ID)
		}
		if g := d.goldens[in.ID]; g.Built {
			if err := loadAndroidInCore(g.Config); err == nil {
				t.Errorf("%s: the iOS core loads Android's config, so it still has Shadowsocks 2022", in.ID)
			}
		}
	}
	t.Logf("%d inputs left out of the iOS build", len(d.iosLeftOut))
}
