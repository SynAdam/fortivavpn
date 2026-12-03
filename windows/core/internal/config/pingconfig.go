package config

import (
	"context"
	"errors"
	"fmt"
)

// A variant test's config: the backend sends a whole core config for some
// variant tests, `{"outbounds": [outbound, helpers...], "log": {...}}`,
// which the app checks with realPingConfig (variant loop contract v2,
// section 1). The first outbound is the one checked, and the others are
// what it dials through. The app takes nothing else from it.

// errConfigShape is a variant test's config that is not the shape above.
var errConfigShape = errors.New("it is not an object with a list of outbounds")

// PingConfig is PingDoor for a variant test's config, raw. Its first
// outbound and its helpers are held to the lists a door's backend outbound
// and helpers are held to (doorOutbound): the protocols Fortiva serves, the
// keys allowed in each place, and helpers that only split the TLS hello. The
// config may hold nothing but "outbounds" and "log", and the check writes its
// own log setting. split and resolve are as for PingDoor.
//
// A *LookupError says a server's name did not resolve; any other error says
// the config cannot be used, and nothing was dialled.
func PingConfig(ctx context.Context, raw, split string, resolve Resolver) (*DoorCheck, error) {
	root, err := decodeJSON([]byte(raw))
	if err != nil {
		return nil, errors.New("it is not JSON")
	}
	m, ok := root.(map[string]any)
	if !ok {
		return nil, errConfigShape
	}
	for key := range m {
		if key != "outbounds" && key != "log" {
			return nil, fmt.Errorf("key %s is not allowed", key)
		}
	}
	list, ok := m["outbounds"].([]any)
	if !ok || len(list) == 0 {
		return nil, errConfigShape
	}
	entry, err := encodeJSON(map[string]any{"outbound": list[0], "helper_outbounds": list[1:]})
	if err != nil {
		return nil, err
	}
	return PingDoor(ctx, string(entry), split, resolve)
}
