package agent

import (
	"context"
	"encoding/json"
	"net/http"
	"reflect"
	"testing"
	"time"
)

// An event's gift as the backend sends it, ending a day from now.
func giftJSON(id int, claimed bool) map[string]any {
	return map[string]any{
		"id":            id,
		"picture":       "tree",
		"ends_at":       time.Now().Add(24 * time.Hour).UTC().Format(time.RFC3339),
		"bytes_per_day": 3 << 30,
		"claimed":       claimed,
		"text":          map[string]any{"language": "en", "title": "A New Year gift", "body": "", "button": "", "added": ""},
	}
}

// The gift of an event for a router with Premium: 7 more days of it, and no
// data.
func premiumGiftJSON(id int, claimed bool) map[string]any {
	g := giftJSON(id, claimed)
	g["bytes_per_day"], g["premium_days"] = 0, 7
	delete(g, "text")
	return g
}

// A gift that cannot be one is none, and never costs the router its doors.
func TestAGiftIsReadAsTheAppReadsIt(t *testing.T) {
	read := func(gift string) *Configs {
		t.Helper()
		var c Configs
		raw := `{"configs":[],"paths":[{"server_id":1,"inbound_id":1,"door":"tcp-reality","uri":"vless://made-up-id@192.0.2.1:443?type=tcp#x"}],"quota":{"unlimited":false,"limit_bytes":4,"remaining_bytes":4,"blocked":false}`
		if gift != "" {
			raw += `,"gift_event":` + gift
		}
		if err := json.Unmarshal([]byte(raw+`}`), &c); err != nil {
			t.Fatalf("gift_event %s cost the answer: %v", gift, err)
		}
		if len(c.Usable()) != 1 {
			t.Fatalf("gift_event %s cost the doors", gift)
		}
		return &c
	}
	now := time.Date(2027, 1, 15, 8, 0, 0, 0, time.UTC)
	good := `{"id":7,"picture":"snow","ends_at":"2027-01-20T20:30:00Z","bytes_per_day":3221225472,"claimed":true,"text":{"language":" EN ","title":" A gift ","body":7,"button":"","added":"Added"}}`
	got := read(good).giftAt(now, nil, nil, nil)
	want := &GiftEvent{ID: 7, Picture: "snow", EndsAt: time.Date(2027, 1, 20, 20, 30, 0, 0, time.UTC), BytesPerDay: 3 << 30, Claimed: true,
		Text: &GiftText{Language: "en", Title: "A gift", Added: "Added"}}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("read %+v, want %+v", got, want)
	}
	for _, bad := range []string{
		"", `null`, `7`, `"gift"`, `[]`,
		`{"id":0,"ends_at":"2027-01-20T20:30:00Z","bytes_per_day":5}`,
		`{"id":"7","ends_at":"2027-01-20T20:30:00Z","bytes_per_day":5}`,
		`{"id":7.5,"ends_at":"2027-01-20T20:30:00Z","bytes_per_day":5}`,
		`{"id":7,"ends_at":"2027-01-20T20:30:00Z","bytes_per_day":0}`,
		`{"id":7,"ends_at":"2027-01-20T20:30:00Z","bytes_per_day":"5"}`,
		`{"id":7,"ends_at":"soon","bytes_per_day":5}`,
		`{"id":7,"ends_at":1800000000,"bytes_per_day":5}`,
		`{"id":7,"bytes_per_day":5}`,
	} {
		if g := read(bad).giftAt(now, nil, nil, nil); g != nil {
			t.Errorf("gift_event %s read as %+v", bad, g)
		}
	}
	// A picture this build does not know is the gift; words without a
	// language are none; claimed is only a plain true.
	odd := read(`{"id":7,"picture":"comet","ends_at":"2027-01-20T20:30:00Z","bytes_per_day":5,"claimed":"yes","text":{"title":"A gift"}}`).giftAt(now, nil, nil, nil)
	if odd == nil || odd.Picture != "gift" || odd.Text != nil || odd.Claimed {
		t.Fatalf("read %+v", odd)
	}
	// Past its end, refused, or taken by this run.
	c := read(good)
	if c.giftAt(want.EndsAt, nil, nil, nil) != nil {
		t.Fatal("a gift shows once its event ended")
	}
	if c.giftAt(now, map[int]bool{7: true}, nil, nil) != nil {
		t.Fatal("a gift that ended shows")
	}
	if c.giftAt(now, nil, map[int]int{7: 0}, nil) != nil {
		t.Fatal("a gift the backend refused shows")
	}
	c.Gift.Claimed = false
	if g := c.giftAt(now, nil, nil, map[int]int{7: 0}); g == nil || !g.Claimed {
		t.Fatalf("a gift taken by this run reads %+v", g)
	}
	// The answer saved on the flash reads back the same.
	saved, _ := json.Marshal(read(good))
	var back Configs
	if err := json.Unmarshal(saved, &back); err != nil || !reflect.DeepEqual(back.giftAt(now, nil, nil, nil), want) {
		t.Fatalf("saved %s, read back %+v (%v)", saved, back.Gift, err)
	}
}

// statusGift is the gift_event of "fortiva status", nil when left out.
func statusGift(t *testing.T, ag *Agent) map[string]any {
	t.Helper()
	raw, err := json.Marshal(ag.Status())
	if err != nil {
		t.Fatal(err)
	}
	var st map[string]any
	if err := json.Unmarshal(raw, &st); err != nil {
		t.Fatal(err)
	}
	g, _ := st["gift_event"].(map[string]any)
	return g
}

// The router asks for an event's gift in English, shows it in its status,
// and "fortiva gift" takes it and fetches the doors again.
func TestTheRouterShowsAnEventsGiftAndTakesIt(t *testing.T) {
	probeURL, _ := probe(t)
	gift := giftJSON(7, false)
	b := &backend{quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}}
	b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": gift} }
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) { o.NoDataWait = time.Hour })
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, map[string]any{"error": GiftNone}) {
		t.Fatalf("with no answer yet, fortiva gift said %v", got)
	}
	start(t, ag)
	waitFor(t, "the status shows the gift", func() bool { return statusGift(t, ag) != nil })
	asked := b.lastAsked()
	if asked["event_gifts"] != true || asked["event_gifts_premium"] != true || asked["lang"] != "en" {
		t.Fatalf("the call for the doors said event_gifts %v, event_gifts_premium %v, lang %v", asked["event_gifts"], asked["event_gifts_premium"], asked["lang"])
	}
	shown := statusGift(t, ag)
	if shown["id"] != float64(7) || shown["picture"] != "tree" || shown["bytes_per_day"] != float64(3<<30) || shown["claimed"] != false || shown["ends_at"] != gift["ends_at"] {
		t.Fatalf("the status shows %v", shown)
	}
	if _, ok := shown["premium_days"]; ok {
		t.Fatalf("the status names Premium days in a gift of data: %v", shown)
	}
	if text, _ := shown["text"].(map[string]any); text["title"] != "A New Year gift" || text["language"] != "en" {
		t.Fatalf("the status shows the words %v", shown["text"])
	}

	// Taken: the status says so at once, and the doors are fetched again.
	fetched := len(b.fetchTimes())
	b.mu.Lock()
	b.quota = Quota{LimitBytes: 4 << 30, RemainingBytes: 4 << 30, EventGiftBytes: 3 << 30}
	gift = giftJSON(7, true)
	b.mu.Unlock()
	got := ag.ClaimGift(ctx)
	if !reflect.DeepEqual(got, map[string]any{"ok": true, "until": "2027-01-20T20:30:00Z"}) {
		t.Fatalf("fortiva gift said %v", got)
	}
	if g := statusGift(t, ag); g == nil || g["claimed"] != true {
		t.Fatalf("after the claim the status shows %v", g)
	}
	b.mu.Lock()
	claims := append([]map[string]any(nil), b.claims...)
	b.mu.Unlock()
	if want := []map[string]any{{"event_id": float64(7)}}; !reflect.DeepEqual(claims, want) {
		t.Fatalf("the backend got the claims %v, want %v", claims, want)
	}
	waitFor(t, "the doors are fetched again", func() bool { return len(b.fetchTimes()) > fetched })
	waitFor(t, "the allowance holds the gift", func() bool {
		q := ag.Status().Quota
		return q != nil && q.EventGiftBytes == 3<<30
	})

	// Taken before: the same, with the day it ends.
	b.mu.Lock()
	b.claimStatus, b.claimBody = http.StatusConflict, `{"detail":{"reason":"already_claimed","message":"x","until":"2027-01-20T20:30:00Z"}}`
	b.mu.Unlock()
	if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, map[string]any{"ok": true, "until": "2027-01-20T20:30:00Z", "already": true}) {
		t.Fatalf("taken before, fortiva gift said %v", got)
	}

	// A failure a later try can mend keeps the gift.
	b.mu.Lock()
	gift = giftJSON(8, false)
	b.mu.Unlock()
	ag.Refresh()
	waitFor(t, "the next event's gift shows", func() bool {
		g := statusGift(t, ag)
		return g != nil && g["id"] == float64(8)
	})
	for _, failed := range []struct {
		status int
		body   string
	}{{http.StatusTooManyRequests, `{"detail":"Too many requests"}`}, {http.StatusInternalServerError, `oops`}, {http.StatusBadRequest, `{"detail":{"reason":"something_new"}}`}} {
		b.mu.Lock()
		b.claimStatus, b.claimBody = failed.status, failed.body
		b.mu.Unlock()
		if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, map[string]any{"error": GiftFailed}) {
			t.Fatalf("answered %d, fortiva gift said %v", failed.status, got)
		}
		if g := statusGift(t, ag); g == nil || g["claimed"] != false {
			t.Fatalf("after a failed claim the status shows %v", g)
		}
	}

	// Refused for good: the gift leaves the status.
	b.mu.Lock()
	b.claimStatus, b.claimBody = http.StatusUnprocessableEntity, `{"detail":{"reason":"ended","message":"x"}}`
	b.mu.Unlock()
	if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, map[string]any{"error": GiftEnded}) {
		t.Fatalf("ended, fortiva gift said %v", got)
	}
	if g := statusGift(t, ag); g != nil {
		t.Fatalf("a refused gift stays in the status: %v", g)
	}
	ag.Refresh()
	time.Sleep(300 * time.Millisecond)
	if g := statusGift(t, ag); g != nil {
		t.Fatalf("a refused gift came back with the next answer: %v", g)
	}
}

// A card with Premium days and no data is a gift; one with neither is none.
func TestAGiftOfPremiumDaysIsRead(t *testing.T) {
	read := func(days, bytes string) *GiftEvent {
		t.Helper()
		var g GiftEvent
		raw := `{"id":7,"picture":"tree","ends_at":"2027-01-20T20:30:00Z"`
		if days != "" {
			raw += `,"premium_days":` + days
		}
		if bytes != "" {
			raw += `,"bytes_per_day":` + bytes
		}
		if err := json.Unmarshal([]byte(raw+`,"claimed":false}`), &g); err != nil {
			t.Fatal(err)
		}
		return &g
	}
	want := &GiftEvent{ID: 7, Picture: "tree", EndsAt: time.Date(2027, 1, 20, 20, 30, 0, 0, time.UTC), PremiumDays: 7}
	for _, bytes := range []string{"0", ""} {
		if got := read("7", bytes); !reflect.DeepEqual(got, want) {
			t.Fatalf("with bytes_per_day %q read %+v, want %+v", bytes, got, want)
		}
	}
	for _, days := range []string{"", "0", "-7", "7.5", `"7"`, "true", "null"} {
		if got := read(days, "0"); got.ID != 0 {
			t.Errorf("premium_days %s and no data read as %+v", days, got)
		}
		if got := read(days, "5"); got.ID != 7 || got.PremiumDays != 0 || got.BytesPerDay != 5 {
			t.Errorf("premium_days %s beside data read as %+v", days, got)
		}
	}
	// The answer saved on the flash reads back the same.
	saved, _ := json.Marshal(want)
	var back GiftEvent
	if err := json.Unmarshal(saved, &back); err != nil || !reflect.DeepEqual(&back, want) {
		t.Fatalf("saved %s, read back %+v (%v)", saved, back, err)
	}
}

// billingAsked counts the calls about Premium the fake backend answered.
func (b *backend) billingAsked() int {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.billingCalls
}

// A router with Premium takes the gift as Premium days: the claim names
// them, the status has the new end at once, Premium is asked about again,
// and the allowance stays as it was.
func TestTheRouterTakesPremiumDays(t *testing.T) {
	probeURL, _ := probe(t)
	gift := premiumGiftJSON(7, false)
	b := &backend{quota: Quota{Unlimited: true}, billing: sells(true, true, true)}
	b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": gift} }
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) { o.NoDataWait = time.Hour })
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	start(t, ag)
	waitFor(t, "the status shows the gift and when Premium ends", func() bool {
		_, until := premiumShown(t, ag)
		return statusGift(t, ag) != nil && until == "2027-03-01T08:30:00Z"
	})
	if g := statusGift(t, ag); g["premium_days"] != float64(7) || g["bytes_per_day"] != float64(0) || g["claimed"] != false {
		t.Fatalf("the status shows %v", g)
	}

	// The call about Premium after the claim is held, so the end in the
	// status is the claim's.
	hold := make(chan struct{})
	b.mu.Lock()
	b.holdBilling = hold
	gift = premiumGiftJSON(7, true)
	b.mu.Unlock()
	asked, fetched := b.billingAsked(), len(b.fetchTimes())
	want := map[string]any{"ok": true, "until": "2027-01-20T20:30:00Z", "premium_days": 7, "premium_until": extendedUntil}
	if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, want) {
		t.Fatalf("fortiva gift said %v, want %v", got, want)
	}
	if buy, until := premiumShown(t, ag); until != extendedUntil || buy != true {
		t.Fatalf("after the claim the status says premium_until %v, buy_on_website %v", until, buy)
	}
	if g := statusGift(t, ag); g == nil || g["claimed"] != true || g["premium_days"] != float64(7) {
		t.Fatalf("after the claim the status shows %v", g)
	}
	b.mu.Lock()
	claims := append([]map[string]any(nil), b.claims...)
	b.mu.Unlock()
	if want := []map[string]any{{"event_id": float64(7), "gift": "premium_days"}}; !reflect.DeepEqual(claims, want) {
		t.Fatalf("the backend got the claims %v, want %v", claims, want)
	}
	waitFor(t, "Premium is asked about again", func() bool { return b.billingAsked() > asked })
	close(hold)
	waitFor(t, "the doors are fetched again", func() bool { return len(b.fetchTimes()) > fetched })
	if q := ag.Status().Quota; q == nil || !q.Unlimited || q.EventGiftBytes != 0 {
		t.Fatalf("after the claim the allowance is %+v", q)
	}
	if _, until := premiumShown(t, ag); until != extendedUntil {
		t.Fatalf("the status says premium_until %v", until)
	}

	// Taken before: the same without the end, which the backend is asked for.
	b.mu.Lock()
	b.claimStatus, b.claimBody = http.StatusConflict, `{"detail":{"reason":"already_claimed","message":"x","until":"2027-01-20T20:30:00Z","premium_days":7}}`
	b.mu.Unlock()
	asked = b.billingAsked()
	want = map[string]any{"ok": true, "until": "2027-01-20T20:30:00Z", "premium_days": 7, "already": true}
	if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, want) {
		t.Fatalf("taken before, fortiva gift said %v, want %v", got, want)
	}
	waitFor(t, "Premium is asked about again", func() bool { return b.billingAsked() > asked })
}

// Premium days refused leave the status, and Premium stays as it was.
func TestPremiumDaysRefusedLeaveTheStatus(t *testing.T) {
	for _, reason := range []string{GiftEnded, GiftNotEligible} {
		probeURL, _ := probe(t)
		b := &backend{quota: Quota{Unlimited: true}, billing: sells(true, true, true)}
		b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": premiumGiftJSON(7, false)} }
		b.claimStatus, b.claimBody = http.StatusUnprocessableEntity, `{"detail":{"reason":"`+reason+`","message":"x"}}`
		ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) { o.NoDataWait = time.Hour })
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		start(t, ag)
		waitFor(t, "the status shows the gift and when Premium ends", func() bool {
			_, until := premiumShown(t, ag)
			return statusGift(t, ag) != nil && until != nil
		})
		if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, map[string]any{"error": reason}) {
			t.Fatalf("%s: fortiva gift said %v", reason, got)
		}
		if g := statusGift(t, ag); g != nil {
			t.Fatalf("%s: a refused gift stays in the status: %v", reason, g)
		}
		if _, until := premiumShown(t, ag); until != "2027-03-01T08:30:00Z" {
			t.Fatalf("%s: the status says premium_until %v", reason, until)
		}
	}
}

// The new end of Premium from a claim's answer goes over what the router
// knew. An answer without a time changes nothing.
func TestAClaimMovesTheEndOfPremium(t *testing.T) {
	var none *Billing
	if got := none.extendedTo(extendedUntil); got == nil || got.until() == nil || got.until().Format(time.RFC3339) != extendedUntil {
		t.Fatalf("with no answer about Premium: %+v", got)
	}
	b := &Billing{}
	b.Premium.Until = "2027-03-01T08:30:00Z"
	before := *b
	if got := b.extendedTo(extendedUntil); !got.Premium.Active || got.Premium.Until != extendedUntil {
		t.Fatalf("extended to %+v", got.Premium)
	}
	if !reflect.DeepEqual(*b, before) {
		t.Fatal("the answer it came from was changed")
	}
	for _, odd := range []string{"", "later"} {
		if got := b.extendedTo(odd); got != b {
			t.Fatalf("an end of %q changed Premium to %+v", odd, got)
		}
	}
}

// The reasons of a refused claim, as the app reads them.
func TestAClaimRefusedSaysWhy(t *testing.T) {
	for _, c := range []struct {
		err     error
		reason  string
		already bool
		until   string
	}{
		{&APIError{Status: 409, Body: `{"detail":{"reason":"already_claimed","until":"2027-01-20T20:30:00Z"}}`}, "", true, "2027-01-20T20:30:00Z"},
		{&APIError{Status: 409, Body: `{"detail":"Conflict"}`}, "", true, ""},
		{&APIError{Status: 422, Body: `{"detail":{"reason":"ended"}}`}, GiftEnded, false, ""},
		{&APIError{Status: 422, Body: `{"detail":{"reason":"not_eligible"}}`}, GiftNotEligible, false, ""},
		{&APIError{Status: 422, Body: `{"detail":[{"msg":"field required"}]}`}, GiftNotEligible, false, ""},
		{&APIError{Status: 404, Body: `{"detail":{"reason":"off"}}`}, GiftOff, false, ""},
		{&APIError{Status: 404, Body: `{"detail":"Device not found"}`}, GiftOff, false, ""},
		{&APIError{Status: 429, Body: `{"detail":"Too many requests"}`}, GiftFailed, false, ""},
		{&APIError{Status: 502, Body: `<html>`}, GiftFailed, false, ""},
		{context.DeadlineExceeded, GiftFailed, false, ""},
	} {
		reason, already, until := giftRefusal(c.err)
		if reason != c.reason || already != c.already || until != c.until {
			t.Errorf("%v: %q %v %q, want %q %v %q", c.err, reason, already, until, c.reason, c.already, c.until)
		}
	}
	// The LuCI page reads these words (status.js, GIFT_GONE).
	if got := []string{GiftNone, GiftEnded, GiftNotEligible, GiftOff, GiftFailed}; !reflect.DeepEqual(got, []string{"no_gift", "ended", "not_eligible", "off", "failed"}) {
		t.Fatalf("the reasons are %q", got)
	}
}

// An answer to a door call sent after a claim or a refusal has the
// backend's word on the gift. One to a call sent before has not: the
// backend made it before the claim.
func TestAnAnswerToALaterCallHasTheBackendsWordOnAGift(t *testing.T) {
	a := &Agent{giftClaimed: map[int]int{7: 3}, giftRefused: map[int]int{8: 3}}
	a.hearGift(&GiftEvent{ID: 7}, 3)
	a.hearGift(&GiftEvent{ID: 8}, 3)
	if _, ok := a.giftClaimed[7]; !ok {
		t.Fatal("an answer made before the claim cleared it")
	}
	if _, ok := a.giftRefused[8]; !ok {
		t.Fatal("an answer made before the refusal cleared it")
	}
	a.hearGift(&GiftEvent{ID: 7, Claimed: true}, 4)
	if _, ok := a.giftClaimed[7]; !ok {
		t.Fatal("an answer that names the gift as taken cleared the claim")
	}
	a.hearGift(&GiftEvent{ID: 7}, 4)
	if _, ok := a.giftClaimed[7]; ok {
		t.Fatal("an answer that names the gift as not taken left the claim")
	}
	a.hearGift(&GiftEvent{ID: 9}, 4)
	if _, ok := a.giftRefused[8]; !ok {
		t.Fatal("another event's answer cleared the refusal")
	}
	a.hearGift(&GiftEvent{ID: 8}, 4)
	if _, ok := a.giftRefused[8]; ok {
		t.Fatal("an answer that names the event left the refusal")
	}
	a.hearGift(nil, 5)
}

// Gifts off for a while: the card leaves the status, and the next answer
// that names the event brings it back. A claim the team cleared for its
// test devices leaves the status as not taken, so it can be taken again.
func TestARefusalThatCanPassAndAClearedClaimFollowTheBackend(t *testing.T) {
	probeURL, _ := probe(t)
	gift := giftJSON(7, false)
	b := &backend{quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}}
	b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": gift} }
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) { o.NoDataWait = time.Hour })
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	start(t, ag)
	waitFor(t, "the status shows the gift", func() bool { return statusGift(t, ag) != nil })

	b.mu.Lock()
	b.claimStatus, b.claimBody = http.StatusNotFound, `{"detail":{"reason":"off","message":"x"}}`
	b.mu.Unlock()
	if got := ag.ClaimGift(ctx); !reflect.DeepEqual(got, map[string]any{"error": GiftOff}) {
		t.Fatalf("off, fortiva gift said %v", got)
	}
	if g := statusGift(t, ag); g != nil {
		t.Fatalf("a refused gift stays in the status: %v", g)
	}
	ag.Refresh()
	waitFor(t, "the next answer brings the gift back", func() bool {
		g := statusGift(t, ag)
		return g != nil && g["claimed"] == false
	})

	b.mu.Lock()
	b.claimStatus, b.claimBody = 0, ""
	gift = giftJSON(7, true)
	b.mu.Unlock()
	if got := ag.ClaimGift(ctx); got["ok"] != true {
		t.Fatalf("fortiva gift said %v", got)
	}
	fetched := len(b.fetchTimes())
	waitFor(t, "the doors are fetched again", func() bool { return len(b.fetchTimes()) > fetched })
	if g := statusGift(t, ag); g == nil || g["claimed"] != true {
		t.Fatalf("after the claim the status shows %v", g)
	}

	// The team clears the claim.
	b.mu.Lock()
	gift = giftJSON(7, false)
	b.mu.Unlock()
	ag.Refresh()
	waitFor(t, "the gift shows as not taken", func() bool {
		g := statusGift(t, ag)
		return g != nil && g["claimed"] == false
	})
}

// Once the event of a gift taken ends, the status's allowance no longer
// names the gift. The numbers stay the backend's until its next answer.
func TestTheAllowanceStopsNamingAGiftWhoseEventEnded(t *testing.T) {
	probeURL, _ := probe(t)
	ends := time.Now().Add(2 * time.Second).UTC().Truncate(time.Second).Add(time.Second)
	gift := giftJSON(7, true)
	gift["ends_at"] = ends.Format(time.RFC3339)
	b := &backend{quota: Quota{LimitBytes: 4 << 30, RemainingBytes: 4 << 30, EventGiftBytes: 3 << 30}}
	b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": gift} }
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		o.NoDataWait = time.Hour
		o.GiftEndWait = func() time.Duration { return time.Hour }
	})
	start(t, ag)
	waitFor(t, "the allowance holds the gift", func() bool {
		q := ag.Status().Quota
		return q != nil && q.EventGiftBytes == 3<<30
	})
	time.Sleep(time.Until(ends) + 50*time.Millisecond)
	q := ag.Status().Quota
	if q == nil || q.EventGiftBytes != 0 || q.LimitBytes != 4<<30 {
		t.Fatalf("after the end the status shows the allowance %+v", q)
	}
	if g := statusGift(t, ag); g != nil {
		t.Fatalf("after the end the status shows the gift %v", g)
	}
}

// Once the event of a gift taken ends, the router asks for the doors again
// after its random wait, as the app does, so the limit and the data left
// drop the gift as soon as the app's do. It asks once: the answer after
// the end starts no other call. A gift not taken asks nothing.
func TestTheDoorsAreAskedForAgainAfterAGiftsEventEnds(t *testing.T) {
	for _, taken := range []bool{true, false} {
		t.Run(map[bool]string{true: "taken", false: "not taken"}[taken], func(t *testing.T) {
			probeURL, _ := probe(t)
			ends := time.Now().Add(2 * time.Second).UTC().Truncate(time.Second).Add(time.Second)
			gift := giftJSON(7, taken)
			gift["ends_at"] = ends.Format(time.RFC3339)
			q := Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}
			if taken {
				q = Quota{LimitBytes: 4 << 30, RemainingBytes: 4 << 30, EventGiftBytes: 3 << 30}
			}
			b := &backend{quota: q}
			b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": gift} }
			const wait = 700 * time.Millisecond
			ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
				o.NoDataWait = time.Hour
				o.GiftEndWait = func() time.Duration { return wait }
			})
			start(t, ag)
			waitFor(t, "the status shows the gift", func() bool { return statusGift(t, ag) != nil })
			// The backend stops adding the gift at the end.
			b.mu.Lock()
			b.quota = Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}
			b.more = nil
			b.mu.Unlock()
			fetched := len(b.fetchTimes())
			time.Sleep(time.Until(ends.Add(wait / 2)))
			if n := len(b.fetchTimes()) - fetched; n != 0 {
				t.Fatalf("%d calls for the doors before the wait after the end ended", n)
			}
			if !taken {
				time.Sleep(wait * 2)
				if n := len(b.fetchTimes()) - fetched; n != 0 {
					t.Fatalf("a gift not taken made %d calls for the doors after its end", n)
				}
				return
			}
			waitFor(t, "the doors are asked for again", func() bool { return len(b.fetchTimes()) > fetched })
			if at := b.fetchTimes()[fetched]; at.Before(ends.Add(wait)) {
				t.Fatalf("asked %v after the end, before the wait of %v", at.Sub(ends), wait)
			}
			waitFor(t, "the allowance without the gift", func() bool {
				q := ag.Status().Quota
				return q != nil && q.LimitBytes == 1<<30 && q.EventGiftBytes == 0
			})
			time.Sleep(wait * 2)
			if n := len(b.fetchTimes()) - fetched; n != 1 {
				t.Fatalf("%d calls for the doors after the end, not 1", n)
			}
		})
	}
}

// A program the backend refused forgets its doors, and the gift with them.
// The end of a gift it took then asks nothing: the program asks again only
// after its wait (RefusedWait), as for any refusal. This test ends the gift
// after the refusal. If the gift ends while the refused call runs, the
// program can ask once more at once (noteRefusal).
func TestARefusedProgramAsksNothingWhenATakenGiftsEventEnds(t *testing.T) {
	probeURL, _ := probe(t)
	ends := time.Now().Add(2 * time.Second).UTC().Truncate(time.Second).Add(time.Second)
	gift := giftJSON(7, true)
	gift["ends_at"] = ends.Format(time.RFC3339)
	b := &backend{quota: Quota{LimitBytes: 4 << 30, RemainingBytes: 4 << 30, EventGiftBytes: 3 << 30}}
	b.more = func(map[string]any) map[string]any { return map[string]any{"gift_event": gift} }
	const wait = 300 * time.Millisecond
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), previewing(testCode), func(o *Options) {
		o.NoDataWait = time.Hour
		o.RefusedWait = time.Hour
		o.GiftEndWait = func() time.Duration { return wait }
	})
	start(t, ag)
	waitFor(t, "the status shows the gift", func() bool { return statusGift(t, ag) != nil })
	b.forbid.Store(refusalBody(RefusedClosed))
	ag.Refresh()
	waitFor(t, "the program says it was refused", func() bool { return ag.Status().State == StateRefused })
	refusedCalls := func() int {
		b.mu.Lock()
		defer b.mu.Unlock()
		return b.refused
	}
	before := refusedCalls()
	time.Sleep(time.Until(ends.Add(3 * wait)))
	if asked := refusedCalls() - before; asked != 0 {
		t.Fatalf("%d calls after the gift's end, within the wait after a refusal", asked)
	}
	if st := ag.Status(); st.State != StateRefused || st.Gift != nil {
		t.Fatalf("state %s, gift %+v after the gift's end", st.State, st.Gift)
	}
}

// The wait after a gift's end is a random part of GiftEndSpread.
func TestTheWaitAfterAGiftsEndIsWithinTheSpread(t *testing.T) {
	seen := map[time.Duration]bool{}
	for range 200 {
		w := randomGiftEndWait()
		if w < 0 || w > GiftEndSpread || w%time.Second != 0 {
			t.Fatalf("a wait of %v", w)
		}
		seen[w] = true
	}
	if len(seen) < 10 {
		t.Fatalf("200 waits took only %d values", len(seen))
	}
}
