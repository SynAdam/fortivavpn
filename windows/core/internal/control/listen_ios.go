//go:build ios

package control

import (
	"context"
	"errors"
	"net"
)

// Address is empty on iOS. The tunnel runs inside the app's packet tunnel
// extension, and the extension calls the core through the iOS binding
// (windows/core/apple), not through a socket. A socket would also be
// something another app could not reach anyway, because each app is in its
// own sandbox.
const Address = ""

var errNoSocket = errors.New("the iOS build has no control socket; the extension calls the core through the binding")

// Listen refuses on iOS. See Address.
func Listen(string) (net.Listener, error) { return nil, errNoSocket }

// Dial refuses on iOS. See Address.
func Dial(context.Context, string) (net.Conn, error) { return nil, errNoSocket }
