package agent

import (
	"context"
	"encoding/json"
	"errors"
	"math/rand/v2"
	"net/http"
	"slices"
	"strings"
	"time"
)

// GiftPictures are the pictures an event's card can have
// (event_gifts.PICTURES in the backend). A name this build does not know is
// drawn as the gift.
var GiftPictures = []string{"gift", "tree", "snow", "fireworks", "flowers", "lantern"}

// GiftText is the team's words for an event's card, in Language. An empty
// part means the page's own words for it.
type GiftText struct {
	Language string `json:"language"`
	Title    string `json:"title"`
	Body     string `json:"body"`
	Button   string `json:"button"`
	Added    string `json:"added"`
}

// GiftEvent is an event's gift as the backend offers it to this router
// (gift_event in the configs answer): BytesPerDay of extra data every day
// until EndsAt, or, for a router with Premium, PremiumDays more days of it,
// added only once the person takes it ("fortiva gift"), as the app reads it
// (GiftEvent in lib/data/models/gift_event.dart). Every number is the
// backend's. EndsAt is the event's end: Premium days can be taken until
// then, and do not end there.
type GiftEvent struct {
	ID          int       `json:"id"`
	Picture     string    `json:"picture"`
	EndsAt      time.Time `json:"ends_at"`
	BytesPerDay int64     `json:"bytes_per_day"`
	PremiumDays int       `json:"premium_days,omitempty"`
	Claimed     bool      `json:"claimed"`
	Text        *GiftText `json:"text,omitempty"`
}

// UnmarshalJSON never fails, so a bad key never costs the router its
// doors. Anything that cannot be a gift, a key of the wrong type included,
// leaves the gift empty (ID 0), which nothing shows: no positive whole id,
// neither an amount of a byte or more nor Premium days, or no end time.
func (g *GiftEvent) UnmarshalJSON(data []byte) error {
	*g = GiftEvent{}
	var raw map[string]json.RawMessage
	if json.Unmarshal(data, &raw) != nil {
		return nil
	}
	var id, days int
	var bytes float64
	var ends string
	if json.Unmarshal(raw["id"], &id) != nil || id <= 0 {
		return nil
	}
	// A card with Premium days gives no data: its bytes_per_day is 0.
	if json.Unmarshal(raw["premium_days"], &days) != nil || days <= 0 {
		days = 0
		if json.Unmarshal(raw["bytes_per_day"], &bytes) != nil || bytes < 1 || bytes > 1<<62 {
			return nil
		}
	}
	if json.Unmarshal(raw["ends_at"], &ends) != nil {
		return nil
	}
	at, err := time.Parse(time.RFC3339Nano, ends)
	if err != nil {
		return nil
	}
	var picture string
	_ = json.Unmarshal(raw["picture"], &picture)
	if !slices.Contains(GiftPictures, picture) {
		picture = "gift"
	}
	var claimed flag
	if v, ok := raw["claimed"]; ok {
		_ = claimed.UnmarshalJSON(v)
	}
	*g = GiftEvent{ID: id, Picture: picture, EndsAt: at.UTC(), BytesPerDay: int64(bytes), PremiumDays: days, Claimed: bool(claimed), Text: giftTextOf(raw["text"])}
	return nil
}

// giftTextOf reads the team's words, or nil when there are none: no
// language. A part that is not a string is empty.
func giftTextOf(data json.RawMessage) *GiftText {
	var raw map[string]json.RawMessage
	if json.Unmarshal(data, &raw) != nil {
		return nil
	}
	part := func(key string) string {
		var s word
		_ = s.UnmarshalJSON(raw[key])
		return strings.TrimSpace(string(s))
	}
	lang := strings.ToLower(part("language"))
	if lang == "" {
		return nil
	}
	return &GiftText{Language: lang, Title: part("title"), Body: part("body"), Button: part("button"), Added: part("added")}
}

// giftAt is the gift of the answer the page shows at now: none without one,
// once its event ended, or while the backend refuses it to this router
// (gone, refused). claimed marks the one this router took before an answer
// says so.
func (c *Configs) giftAt(now time.Time, gone map[int]bool, refused, claimed map[int]int) *GiftEvent {
	if c == nil || c.Gift == nil || c.Gift.ID <= 0 || !c.Gift.EndsAt.After(now) || gone[c.Gift.ID] {
		return nil
	}
	if _, no := refused[c.Gift.ID]; no {
		return nil
	}
	g := *c.Gift
	_, took := claimed[g.ID]
	g.Claimed = g.Claimed || took
	return &g
}

// hearGift takes the backend's word on the gift g of the answer to door
// call number sent, when the call left after this run's claim of it. An
// answer that names the event offers it again, so a refusal that can pass
// no longer holds. One that names it as not taken clears the claim: the
// team cleared the claims of its test devices. Called with mu held.
func (a *Agent) hearGift(g *GiftEvent, sent int) {
	if g == nil {
		return
	}
	if at, ok := a.giftRefused[g.ID]; ok && sent > at {
		delete(a.giftRefused, g.ID)
	}
	if at, ok := a.giftClaimed[g.ID]; ok && sent > at && !g.Claimed {
		delete(a.giftClaimed, g.ID)
	}
}

// GiftEndSpread is the longest wait, after the event of a gift taken ends,
// before the doors are asked for again (watchGiftEnd). Each router waits a
// random part of it, so the routers that took the gift do not all call at
// once, as the app waits (DedicatedState.giftEndSpread).
const GiftEndSpread = 5 * time.Minute

func randomGiftEndWait() time.Duration {
	return time.Duration(rand.Int64N(int64(GiftEndSpread/time.Second)+1)) * time.Second
}

// watchGiftEnd asks for the doors again Options.GiftEndWait after the
// event of the gift in the last answer ends, when its allowance names the
// gift: the backend stops adding it then, and its next answer says so, as
// the app asks (DedicatedState._watchGiftEnd). Status leaves the gift's
// part out from the end. An answer fetched after the end needs no call,
// so one that still names the gift never starts another. Called with mu
// held, after each answer.
func (a *Agent) watchGiftEnd() {
	a.stopGiftEndLocked()
	c := a.configs
	if c == nil || c.Gift == nil || c.Quota.Unlimited || c.Quota.EventGiftBytes <= 0 || !c.FetchedAt.Before(c.Gift.EndsAt) {
		return
	}
	spread := a.o.GiftEndWait
	if spread == nil {
		spread = randomGiftEndWait
	}
	a.giftEnd = time.AfterFunc(max(time.Until(c.Gift.EndsAt), 0)+spread(), a.Refresh)
}

// stopGiftEnd stops the call of watchGiftEnd, as Run ends.
func (a *Agent) stopGiftEnd() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.stopGiftEndLocked()
}

func (a *Agent) stopGiftEndLocked() {
	if a.giftEnd != nil {
		a.giftEnd.Stop()
		a.giftEnd = nil
	}
}

// The reasons "fortiva gift" gives when the gift was not added. The first
// four are the backend's own; the page hides the card for them. Failed is
// anything a later try can mend: no answer, too many tries, a backend
// error.
const (
	GiftNone        = "no_gift"
	GiftEnded       = "ended"
	GiftNotEligible = "not_eligible"
	GiftOff         = "off"
	GiftFailed      = "failed"
)

// giftRefusal is the reason of a refused claim, as the app reads it
// (EventGiftService.refusal): the backend's reason first, then the status
// alone for a plain refusal. already says the router took it before.
func giftRefusal(err error) (reason string, already bool, until string) {
	var apiErr *APIError
	if !errors.As(err, &apiErr) {
		return GiftFailed, false, ""
	}
	var body struct {
		Detail json.RawMessage `json:"detail"`
	}
	var detail struct {
		Reason word `json:"reason"`
		Until  word `json:"until"`
	}
	if json.Unmarshal([]byte(apiErr.Body), &body) == nil {
		_ = json.Unmarshal(body.Detail, &detail)
	}
	switch string(detail.Reason) {
	case "already_claimed":
		return "", true, string(detail.Until)
	case GiftEnded, GiftNotEligible, GiftOff:
		return string(detail.Reason), false, ""
	}
	switch apiErr.Status {
	case http.StatusConflict:
		return "", true, ""
	case http.StatusNotFound:
		// The backend lost the router. The next registration mends it, and
		// the answer after it brings the gift back (hearGift).
		return GiftOff, false, ""
	case http.StatusUnprocessableEntity:
		return GiftNotEligible, false, ""
	}
	return GiftFailed, false, ""
}

// ClaimGift takes the gift of the event in the last answer, as the app's
// card does (EventGiftState.claim), and fetches the doors again so the
// allowance holds it. It answers {"ok": true, "until": ...} once the gift
// is the router's, also when it was before ("already": true), and
// {"error": reason} otherwise (the Gift reasons above). A gift of Premium
// days answers with "premium_days" too, and with "premium_until", when the
// router's Premium ends with them, when the backend said so. The claim
// names that gift, because the backend gives the one the card showed or
// refuses, and the agent asks about Premium again for its new end. For
// ended the gift is left out of the status until the program starts again.
// For not_eligible and off it is left out until an answer to a later call
// names the event again (hearGift).
func (a *Agent) ClaimGift(ctx context.Context) map[string]any {
	a.mu.Lock()
	gift := a.configs.giftAt(time.Now(), a.giftGone, a.giftRefused, a.giftClaimed)
	a.mu.Unlock()
	if gift == nil {
		return map[string]any{"error": GiftNone}
	}
	var out struct {
		Until        word `json:"until"`
		PremiumUntil word `json:"premium_until"`
	}
	body := map[string]any{"event_id": gift.ID}
	if gift.PremiumDays > 0 {
		body["gift"] = "premium_days"
	}
	err := a.o.API.Post(ctx, "/api/v1/devices/"+a.DeviceID()+"/event-gift/claim", body, &out, false)
	until, already, reason := string(out.Until), false, ""
	if err != nil {
		reason, already, until = giftRefusal(err)
	}
	if reason != "" {
		a.mu.Lock()
		switch reason {
		case GiftFailed:
		case GiftEnded:
			if a.giftGone == nil {
				a.giftGone = map[int]bool{}
			}
			a.giftGone[gift.ID] = true
		default:
			if a.giftRefused == nil {
				a.giftRefused = map[int]int{}
			}
			a.giftRefused[gift.ID] = a.fetches
		}
		a.mu.Unlock()
		return map[string]any{"error": reason}
	}
	a.mu.Lock()
	if a.giftClaimed == nil {
		a.giftClaimed = map[int]int{}
	}
	a.giftClaimed[gift.ID] = a.fetches
	premiumUntil := string(out.PremiumUntil)
	if gift.PremiumDays > 0 {
		a.billing = a.billing.extendedTo(premiumUntil)
	}
	a.mu.Unlock()
	a.Refresh()
	if gift.PremiumDays > 0 {
		a.readBilling(true)
	}
	if until == "" {
		until = gift.EndsAt.Format(time.RFC3339)
	}
	answer := map[string]any{"ok": true, "until": until}
	if gift.PremiumDays > 0 {
		answer["premium_days"] = gift.PremiumDays
		if premiumUntil != "" {
			answer["premium_until"] = premiumUntil
		}
	}
	if already {
		answer["already"] = true
	}
	return answer
}
