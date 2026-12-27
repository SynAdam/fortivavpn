package agent

import (
	"context"
	"time"
)

// Billing is what the router keeps of the backend's answer about Premium
// (GET /devices/{id}/billing), as the app's BillingState reads it: whether
// Premium is on sale (enabled), whether the backend takes keys
// (rails.codes), and the router's own Premium. The key itself
// (premium.code) and the plans are not kept. It lives in memory only and is
// never written to the flash.
type Billing struct {
	Enabled bool `json:"enabled"`
	Rails   struct {
		Codes bool `json:"codes"`
	} `json:"rails"`
	Premium struct {
		Active bool   `json:"active"`
		Until  string `json:"until"`
	} `json:"premium"`
}

// buyOnWebsite says whether the website sells a key the router can take, as
// BillingState.buysOnWebsite says for the Windows and Mac apps.
func (b *Billing) buyOnWebsite() bool {
	return b != nil && b.Enabled && b.Rails.Codes
}

// until is when the router's Premium ends, or nil when it is not Premium or
// the answer names no end.
func (b *Billing) until() *time.Time {
	if b == nil || !b.Premium.Active {
		return nil
	}
	at, err := time.Parse(time.RFC3339, b.Premium.Until)
	if err != nil {
		return nil
	}
	at = at.UTC()
	return &at
}

// extendedTo is b with the router's Premium on until at, as the answer to a
// claim of an event's Premium days says (ClaimGift), so the status has the
// new end before the next answer about Premium. b itself without a time. b
// is not changed.
func (b *Billing) extendedTo(at string) *Billing {
	if _, err := time.Parse(time.RFC3339, at); err != nil {
		return b
	}
	var next Billing
	if b != nil {
		next = *b
	}
	next.Premium.Active, next.Premium.Until = true, at
	return &next
}

// readBilling asks the backend about Premium, and then about the creators'
// codes this device used, in the background, so nothing waits for it, a
// connect least of all. The calls go one at a time, and one
// asked for while another is under way starts after it, so an answer from
// before a Premium code never comes last. Unless now is set, it asks at most
// once every BillingEvery. A call that fails leaves no answer, so the page
// offers nothing the backend did not say.
func (a *Agent) readBilling(now bool) {
	a.mu.Lock()
	ctx := a.life
	if ctx == nil || a.billingQueued || !now && time.Since(a.billingAt) < a.o.BillingEvery {
		a.mu.Unlock()
		return
	}
	a.billingQueued = true
	a.billingCalls.Add(1)
	a.mu.Unlock()
	go func() {
		defer a.billingCalls.Done()
		select {
		case a.billingOne <- struct{}{}:
			defer func() { <-a.billingOne }()
		case <-ctx.Done():
			return
		}
		a.mu.Lock()
		a.billingQueued = false
		a.billingAt = time.Now()
		a.mu.Unlock()
		var b Billing
		err := a.o.API.Get(ctx, "/api/v1/devices/"+a.DeviceID()+"/billing", &b, false)
		if ctx.Err() != nil {
			return
		}
		a.mu.Lock()
		a.billing = &b
		if err != nil {
			a.billing = nil
		}
		a.mu.Unlock()
		if err != nil {
			a.o.Logf("[agent] billing: %s", describe(err))
		}
		// The backend answers 404 while it has creators' codes off, and the
		// status then names none.
		codes := &codesAnswer{}
		if err := a.o.API.Get(ctx, a.codesPath(), codes, false); err != nil {
			codes = nil
		}
		if ctx.Err() != nil {
			return
		}
		a.mu.Lock()
		a.codes = codes
		a.mu.Unlock()
	}()
}

// stopBilling waits for the calls readBilling started, which end with ctx,
// and lets it start no more.
func (a *Agent) stopBilling() {
	a.mu.Lock()
	a.life = nil
	a.mu.Unlock()
	a.billingCalls.Wait()
}

// runContext keeps ctx for the calls readBilling makes, which end with Run.
func (a *Agent) runContext(ctx context.Context) {
	a.mu.Lock()
	a.life = ctx
	a.mu.Unlock()
}
