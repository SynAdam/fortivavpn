package agent

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

// PreviewHeader carries the preview code of a build the backend serves only
// to the people it gave a code to: the terminal build, while it is a closed
// preview. The router sends none.
const PreviewHeader = "X-Preview-Code"

// The words of the backend's refusal of such a build: detail.error of its
// 403 to /devices/register and /configs/dedicated.
const (
	// RefusedClosed: the preview is closed.
	RefusedClosed = "preview_closed"
	// RefusedCode: the call had no code, or one the backend does not take.
	RefusedCode = "preview_code"
)

// Refusal is the backend's refusal of this program. Message is the
// backend's own sentence for the person.
type Refusal struct {
	Word    string `json:"word"`
	Message string `json:"message"`
}

// refusalOf reads err as the backend's refusal of this program. Only a 403
// with one of the two words is one: any other 403, as from a proxy on the
// way, never costs the program its doors.
func refusalOf(err error) (Refusal, bool) {
	var apiErr *APIError
	if !errors.As(err, &apiErr) || apiErr.Status != http.StatusForbidden {
		return Refusal{}, false
	}
	var body struct {
		Detail struct {
			Error   string `json:"error"`
			Message string `json:"message"`
		} `json:"detail"`
	}
	if json.Unmarshal([]byte(apiErr.Body), &body) != nil {
		return Refusal{}, false
	}
	r := Refusal{Word: body.Detail.Error, Message: strings.TrimSpace(body.Detail.Message)}
	switch r.Word {
	case RefusedClosed:
		if r.Message == "" {
			r.Message = "The preview is closed."
		}
	case RefusedCode:
		if r.Message == "" {
			r.Message = "This program needs a valid preview code."
		}
	default:
		return Refusal{}, false
	}
	return r, true
}

// noteRefusal keeps the backend's refusal when err is one, and forgets the
// doors: a program the backend refuses does not go on with the ones it was
// given before. It reports whether err was one.
func (a *Agent) noteRefusal(err error) bool {
	r, ok := refusalOf(err)
	if !ok {
		return false
	}
	a.mu.Lock()
	a.refused = &r
	a.configs, a.doors = nil, nil
	// The gift went with the doors, so the end of its event asks nothing
	// before the wait (watchGiftEnd). One case is left: when the timer fired
	// while the refused call ran, its poke is still in wake, and the program
	// asks once more at once and is refused again. Taking the poke out here
	// would also drop a connect sent in that time.
	a.stopGiftEndLocked()
	a.mu.Unlock()
	if err := a.o.Store.ForgetConfigs(); err != nil {
		a.o.Logf("[agent] forget the doors: %v", err)
	}
	return true
}

// refusal is the backend's last refusal, or nil.
func (a *Agent) refusal() *Refusal {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.refused
}

// waitRefused closes the tunnel if one is up, says why, and waits
// RefusedWait, or until the person asks again (connect, refresh). Then the
// next round asks the backend again.
func (a *Agent) waitRefused(ctx context.Context, r Refusal) {
	if a.o.Tunnel.Status().State != engine.Disconnected {
		a.o.Hook("down")
		a.o.Tunnel.Disconnect()
		a.event("disconnected", map[string]any{"diag": map[string]any{"reason": "refused"}})
		a.flush(ctx)
	}
	a.setState(StateRefused, r.Message)
	a.sleep(ctx, a.o.RefusedWait)
	a.mu.Lock()
	a.refused = nil
	a.mu.Unlock()
}
