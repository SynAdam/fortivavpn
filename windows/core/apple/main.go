//go:build ios || darwin

// Command apple is the iOS binding of the tunnel core. ios/core/build.sh
// builds it with -buildmode=c-archive and wraps it in
// FortivaCore.framework. The packet tunnel extension runs the tunnel with
// it, and the app checks doors with it.
//
// Every function takes and returns JSON text as a C string, and the caller
// frees each returned string with FortivaFree. internal/binding says what
// each one does. The header the framework ships, FortivaCore.h in this
// folder, declares the same four functions with const parameters.
//
// It lives in windows/core because Go lets only code inside windows/core
// import windows/core/internal.
//
// It imports no Xray-core feature of its own: the engine imports the ones
// its configurations use (internal/engine/features.go), and nothing else
// may be added here. ios/core/build.sh refuses a build that links
// main/distro/all or Go's net/http/pprof.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"unsafe"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/binding"
)

// FortivaInit starts the binding afresh (binding.Init).
//
//export FortivaInit
func FortivaInit(params *C.char) *C.char {
	return C.CString(string(binding.Init([]byte(C.GoString(params)))))
}

// FortivaCall answers one call (binding.Call).
//
//export FortivaCall
func FortivaCall(request *C.char) *C.char {
	return C.CString(string(binding.Call([]byte(C.GoString(request)))))
}

// FortivaAttachTun attaches the extension's utun descriptor to the tunnel
// that the call "prepare" started (binding.AttachTun). The core keeps a
// copy of fd and closes the copy itself; fd stays the caller's.
//
//export FortivaAttachTun
func FortivaAttachTun(fd C.int) *C.char {
	return C.CString(string(binding.AttachTun(int(fd))))
}

// FortivaFree frees a string the other functions returned.
//
//export FortivaFree
func FortivaFree(text *C.char) {
	C.free(unsafe.Pointer(text))
}

func main() {}
