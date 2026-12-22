package agent

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// premiumShown is what "fortiva status" says of Premium: its keys
// buy_on_website and premium_until, nil when left out.
func premiumShown(t *testing.T, ag *Agent) (buy, until any) {
	t.Helper()
	raw, err := json.Marshal(ag.Status())
	if err != nil {
		t.Fatal(err)
	}
	var st map[string]any
	if err := json.Unmarshal(raw, &st); err != nil {
		t.Fatal(err)
	}
	return st["buy_on_website"], st["premium_until"]
}

// sells is a billing answer: Premium on sale or not, keys taken or not, and
// the router's Premium.
func sells(enabled, codes, premium bool) map[string]any {
	return map[string]any{
		"enabled": enabled,
		"rails":   map[string]any{"google_play": false, "codes": codes},
		"premium": map[string]any{"active": premium, "until": "2027-03-01T08:30:00Z", "code": "K7QD-3MWX-9TZB-H2CF"},
		"plans":   []any{},
	}
}

func (b *backend) answerBilling(answer map[string]any) {
	b.mu.Lock()
	b.billing = answer
	b.mu.Unlock()
}

func TestTheStatusOffersTheWebsiteOnlyWhenTheBackendSellsKeys(t *testing.T) {
	probeURL, _ := probe(t)
	// A router with no door to connect through asks the backend again every
	// NoDataWait, and about Premium after each answer.
	b := &backend{quota: Quota{Unlimited: true}}
	dir := t.TempDir()
	ag, _ := testAgent(t, b, probeURL, dir, func(o *Options) {
		o.NoDataWait, o.BillingEvery = 50*time.Millisecond, time.Millisecond
	})
	if buy, until := premiumShown(t, ag); buy != nil || until != nil {
		t.Fatalf("before any answer the status says buy_on_website %v, premium_until %v", buy, until)
	}
	start(t, ag)

	shows := func(what string, wantBuy, wantUntil any) {
		t.Helper()
		waitFor(t, what, func() bool {
			buy, until := premiumShown(t, ag)
			return buy == wantBuy && until == wantUntil
		})
	}
	b.answerBilling(sells(true, true, true))
	shows("the status offers the website and names the day Premium ends", true, "2027-03-01T08:30:00Z")

	// Nothing of it is written to the flash.
	files, _ := os.ReadDir(dir)
	for _, f := range files {
		data, _ := os.ReadFile(filepath.Join(dir, f.Name()))
		for _, kept := range []string{"2027-03-01", "K7QD", "codes", "buy_on_website"} {
			if strings.Contains(string(data), kept) {
				t.Fatalf("%s holds %q from the billing answer", f.Name(), kept)
			}
		}
	}

	b.answerBilling(sells(true, false, true))
	shows("a backend that takes no keys is offered nothing", nil, "2027-03-01T08:30:00Z")
	b.answerBilling(sells(true, true, false))
	shows("a router without Premium names no end", true, nil)
	b.answerBilling(sells(false, true, true))
	shows("with sales off the website is not offered, and Premium still ends on its day", nil, "2027-03-01T08:30:00Z")
	b.answerBilling(sells(true, true, true))
	shows("the website is offered again", true, "2027-03-01T08:30:00Z")
	b.answerBilling(nil)
	shows("a call that fails leaves both out", nil, nil)
}

func TestAPremiumCodeAsksAboutPremiumAgain(t *testing.T) {
	probeURL, _ := probe(t)
	b := &backend{quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}, billing: sells(true, true, false)}
	// The default wait between asks, a minute: only the code can ask again
	// within this test.
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	start(t, ag)
	waitFor(t, "the status offers the website", func() bool {
		buy, _ := premiumShown(t, ag)
		return buy == true
	})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if _, err := ag.Redeem(ctx, "ABCD-1234"); err != nil {
		t.Fatal(err)
	}
	waitFor(t, "the status names the day the new Premium ends", func() bool {
		_, until := premiumShown(t, ag)
		return until == redeemedUntil
	})
}

func TestAnAnswerFromBeforeAPremiumCodeNeverComesLast(t *testing.T) {
	probeURL, _ := probe(t)
	b := &backend{
		quota:       Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
		billing:     sells(true, true, false),
		holdBilling: make(chan struct{}),
	}
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	start(t, ag)
	// The call made after register is slow to answer, and its answer is from
	// before the code.
	waitFor(t, "a call about Premium is under way", func() bool { return b.billingHeld.Load() == 1 })
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if _, err := ag.Redeem(ctx, "ABCD-1234"); err != nil {
		t.Fatal(err)
	}
	close(b.holdBilling)
	waitFor(t, "the status names the day the new Premium ends", func() bool {
		_, until := premiumShown(t, ag)
		return until == redeemedUntil
	})
}

func TestABillingCallThatHangsDoesNotHoldUpAConnect(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := &backend{
		paths:       []Path{{ServerID: 1, InboundID: 1, Door: "tcp-reality", URI: door(t, probeAddr)}},
		quota:       Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
		billing:     sells(true, true, false),
		holdBilling: make(chan struct{}),
	}
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	start(t, ag)
	waitFor(t, "the router is connected", func() bool { return ag.Status().State == StateConnected })
	if b.billingHeld.Load() == 0 {
		t.Fatal("the router connected only after the call about Premium ended")
	}
	if buy, _ := premiumShown(t, ag); buy != nil {
		t.Fatalf("the website is offered before the answer came (%v)", buy)
	}
	close(b.holdBilling)
	waitFor(t, "the answer that was held reaches the status", func() bool {
		buy, _ := premiumShown(t, ag)
		return buy == true
	})
}
