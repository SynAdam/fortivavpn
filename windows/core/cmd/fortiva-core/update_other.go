//go:build !windows

package main

import "encoding/json"

// startUpdate is left out away from Windows: the Mac app replaces itself,
// with no help from the daemon (lib/services/desktop_update.dart), and the
// router's package manager updates the router.
var startUpdate func(json.RawMessage) (any, error)

// relaunchAfterUpdate does nothing away from Windows.
func relaunchAfterUpdate(func(string, ...any)) {}
