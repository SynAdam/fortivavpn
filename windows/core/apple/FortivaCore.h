// FortivaCore: the tunnel core of the Fortiva iOS app.
//
// Built from windows/core/apple by ios/core/build.sh. Every function takes
// and returns JSON text, and the caller frees each returned string with
// FortivaFree. windows/core/internal/binding says what each one does.
//
// FortivaInit, FortivaCall and FortivaAttachTun block until they have an
// answer. The call "prepare" can take more than 8 seconds (door lookups,
// then a fetch through the doors), and a door check up to its timeout.
// Never call them on the main thread: a blocked main thread freezes the
// app, and iOS's watchdog can end it. Use a background queue, and reply
// to Flutter on the main thread.

#ifndef FORTIVA_CORE_H
#define FORTIVA_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

// Starts the binding afresh: {"process": ..., "stateDir": ...,
// "assetDir": ..., "memoryLimitMiB": ..., "gcPercent": ..., "debug": ...,
// "version": ...}. "process" is "extension" in the packet tunnel
// extension and "app" in the app. It names the crash files in stateDir,
// so the two processes can share the app group's folder without taking
// each other's crash traces.
char *FortivaInit(const char *params);

// Answers one call: {"v": 1, "method": ..., "params": {...}}.
//
// setNat64 ({"prefixes": [...], "ipv4": bool}) applies to every dial in
// the process, the door checks included. While our tunnel is up, the
// app's own sockets go through the tunnel, and the tunnel refuses IPv6.
// So the app sends "ipv4": false only once its door checks are bound to
// the physical interface; until then it sends "ipv4": true while
// connected, or every check of an IPv4 door would be translated to IPv6
// and refused.
char *FortivaCall(const char *request);

// Attaches the utun descriptor to the tunnel the call "prepare" started.
// The core keeps a copy of fd; fd stays the caller's.
char *FortivaAttachTun(int fd);

// Frees a string the other functions returned.
void FortivaFree(char *text);

#ifdef __cplusplus
}
#endif

#endif
