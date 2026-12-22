package main

import (
	"context"
	"net"
	"slices"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// endSeenWait is the longest a stop of the service keeps the pipe open for
// the app to mark the tunnel's end seen ([closeTunnel]). Windows gives the
// stop 20 seconds (internal/service).
const endSeenWait = 3 * time.Second

// servePipe serves the app's calls on l until ctx ends, then closes the
// tunnel before the pipe ([closeTunnel]).
func servePipe(ctx context.Context, srv *control.Server, l net.Listener, eng *engine.Engine, ends calls.Ends, logf func(string, ...any)) error {
	// The pipe has a context of its own, so it outlives ctx.
	pipe, closePipe := context.WithCancel(context.Background())
	defer closePipe()
	served := make(chan error, 1)
	go func() { served <- srv.Serve(pipe, l) }()

	var err error
	select {
	case err = <-served:
	case <-ctx.Done():
		closeTunnel(srv, eng, ends, logf)
		closePipe()
		err = <-served
	}
	// Also a tunnel that a connect started while the pipe waited.
	eng.Close()
	return err
}

// closeTunnel closes the tunnel for the service's stop while the pipe is
// still open, and waits for the app to mark its end seen.
//
// The engine keeps the end before any watcher hears of it (engine.Runs), so
// an app with its window open hears "disconnected" with the reason killed,
// files that, and marks the end seen ("tunnelEndsFiled"). Closed after the
// pipe, the app heard only that the pipe went and filed a drop of its own,
// and its next launch filed the kept end as a second one.
//
// It waits until the app has marked the end, or [endSeenWait]. With no call
// open, no app is there to mark it, and it does not wait.
func closeTunnel(srv *control.Server, eng *engine.Engine, ends calls.Ends, logf func(string, ...any)) {
	if ends == nil {
		eng.Close()
		return
	}
	app := srv.Open() > 0
	before := unfiled(ends)
	eng.Close()
	var kept []string
	for _, id := range unfiled(ends) {
		if !slices.Contains(before, id) {
			kept = append(kept, id)
		}
	}
	// The app's watch, open before the close, may be between two calls now.
	if len(kept) == 0 || !(app || srv.Open() > 0) {
		return
	}
	deadline := time.Now().Add(endSeenWait)
	for slices.ContainsFunc(unfiled(ends), func(id string) bool { return slices.Contains(kept, id) }) {
		if time.Now().After(deadline) {
			logf("[core] the app did not mark the tunnel's end seen in %s", endSeenWait)
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// unfiled is the ids of the ends the app has not filed.
func unfiled(ends calls.Ends) []string {
	var ids []string
	for _, e := range ends.Unfiled() {
		if id, ok := e["id"].(string); ok {
			ids = append(ids, id)
		}
	}
	return ids
}
