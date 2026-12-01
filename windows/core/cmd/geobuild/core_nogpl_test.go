//go:build fortiva_nogpl

package main

// wantIOSCore is set when the tests are built with the iOS build's tag.
// They must then run on the iOS core, staged by ios/core/stage.sh and
// chosen with -modfile=../../ios/core/.src/go.ios.mod.
const wantIOSCore = true
