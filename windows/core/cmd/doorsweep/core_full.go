//go:build !fortiva_nogpl

package main

// coreBuild names the core this program dials with. Built without the
// fortiva_nogpl tag it is the full core of Android and the desktop, which
// has Shadowsocks 2022; the iOS app does not. coreName is the same in one
// word, for each result.
const (
	coreBuild = "full build, not the iOS one"
	coreName  = "full"
)
