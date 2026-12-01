//go:build !fortiva_nogpl

package main

// wantIOSCore: see core_nogpl_test.go. Without the tag the tests run on
// the full core of Android and the desktop.
const wantIOSCore = false
