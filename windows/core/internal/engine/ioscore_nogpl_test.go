//go:build fortiva_nogpl

package engine

// wantIOSCore is set when the tests are built with the iOS build's tag.
// They must then run on the iOS core, staged by ios/core/stage.sh and
// chosen with -modfile=../../ios/core/.src/go.ios.mod, and the tests that
// check its patches fail rather than skip when they do not find them.
const wantIOSCore = true
