package agent

import (
	"context"
	"encoding/json"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"
)

const (
	saraTerms = `{"code":"SARA","state":"active","mode":"on","terms":{"until":"2027-02-01T00:00:00Z","benefits":[{"kind":"data_gift","mb_per_day":2048,"days":30}]},"can_use":true}`
	saraUsed  = `{"code":"SARA","mode":"on","gift":{"bytes_per_day":2147483648,"until":"2099-01-30T10:00:00Z"},"discount":null}`
)

// asJSON is v as "fortiva redeem" and "fortiva status" print it.
func asJSON(t *testing.T, v any) string {
	t.Helper()
	out, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(out)
}

// calls takes the calls the backend got about codes since the last look.
func (b *backend) calls() (codes, redeemed []string) {
	b.mu.Lock()
	defer b.mu.Unlock()
	codes, redeemed = b.codeCalls, b.redeemed
	b.codeCalls, b.redeemed = nil, nil
	return codes, redeemed
}

func TestACreatorsCodeIsAppliedOnlyOnceThePersonSawItsTerms(t *testing.T) {
	probeURL, _ := probe(t)
	used := false
	b := &backend{quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}, billing: sells(true, true, false)}
	b.creators = func(call string) (int, string) {
		switch call {
		case "GET /SARA/preview":
			return http.StatusOK, saraTerms
		case "POST /redeem":
			used = true
			return http.StatusOK, saraUsed
		case "GET ":
			if used {
				return http.StatusOK, `{"mode":"on","codes":[` + saraUsed + `]}`
			}
			return http.StatusOK, `{"mode":"on","codes":[]}`
		}
		return http.StatusUnprocessableEntity, `{"detail":{"reason":"unknown_code","message":"no"}}`
	}
	// The default wait between asks, a minute: only the code can ask again
	// within this test.
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	start(t, ag)
	waitFor(t, "the backend is asked about Premium", func() bool { buy, _ := premiumShown(t, ag); return buy == true })
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	apply := func(code string, yes bool) string {
		t.Helper()
		out, err := ag.ApplyCode(ctx, code, yes)
		if err != nil {
			t.Fatalf("%s: %v", code, err)
		}
		return asJSON(t, out)
	}

	got := apply("SARA", false)
	for _, want := range []string{`"ok":false`, `"confirm":"Not applied yet.`, `"mb_per_day":2048`, `"can_use":true`} {
		if !strings.Contains(got, want) {
			t.Fatalf("the terms lack %s: %s", want, got)
		}
	}
	if codes, redeemed := b.calls(); !reflect.DeepEqual(codes, []string{"GET /SARA/preview null"}) || redeemed != nil {
		t.Fatalf("showing the terms asked %q and redeemed %q", codes, redeemed)
	}
	if ag.Status().YourCode != nil {
		t.Fatalf("a code is in use before it was applied: %s", asJSON(t, ag.Status().YourCode))
	}

	if got := apply("SARA", true); !strings.Contains(got, `"creator":true`) || !strings.Contains(got, `"ok":true`) || !strings.Contains(got, `"bytes_per_day":2147483648`) {
		t.Fatalf("applied: %s", got)
	}
	if codes, redeemed := b.calls(); !reflect.DeepEqual(codes, []string{`POST /redeem {"code":"SARA","source":"typed"}`}) || redeemed != nil {
		t.Fatalf("applying asked %q and redeemed %q", codes, redeemed)
	}
	waitFor(t, "the status names the code in use", func() bool {
		return asJSON(t, ag.Status().YourCode) == `{"code":"SARA","gift":{"bytes_per_day":2147483648,"until":"2099-01-30T10:00:00Z"}}`
	})

	// A code the backend does not know as a creator's goes on as a gift code,
	// with and without --yes, and a key is not asked about at all.
	for _, one := range []struct {
		code  string
		yes   bool
		codes []string
	}{
		{"GIFT-77", false, []string{"GET /GIFT-77/preview null"}},
		{"abcd-1234-efgh-5678", false, nil},
		{"ABCD-1234-EFGH-5678", true, nil},
	} {
		if got := apply(one.code, one.yes); got != `{"ok":true,"result":{"premium":true}}` {
			t.Fatalf("%s: %s", one.code, got)
		}
		if codes, redeemed := b.calls(); !reflect.DeepEqual(codes, one.codes) || !reflect.DeepEqual(redeemed, []string{one.code}) {
			t.Fatalf("%s asked %q and redeemed %q", one.code, codes, redeemed)
		}
	}
}

func TestACodeWhileCreatorsCodesAreOffIsRedeemedAsBefore(t *testing.T) {
	probeURL, _ := probe(t)
	b := &backend{quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}}
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, yes := range []bool{false, true} {
		out, err := ag.ApplyCode(ctx, "SA/RA", yes)
		if err != nil || asJSON(t, out) != `{"ok":true,"result":{"premium":true}}` {
			t.Fatalf("%v, %v", out, err)
		}
		if _, redeemed := b.calls(); !reflect.DeepEqual(redeemed, []string{"SA/RA"}) {
			t.Fatalf("redeemed %q", redeemed)
		}
	}
}

func TestARefusedCreatorsCodeSaysWhy(t *testing.T) {
	probeURL, _ := probe(t)
	b := &backend{quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}}
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, one := range []struct {
		yes    bool
		status int
		body   string
		want   string
	}{
		{true, http.StatusConflict, `{"detail":{"reason":"one_code_only"}}`, `{"detail":"{\"detail\":{\"reason\":\"one_code_only\"}}","ok":false,"reason":"one_code_only","status":409}`},
		{false, http.StatusTooManyRequests, `{"detail":"Too many"}`, `{"detail":"{\"detail\":\"Too many\"}","ok":false,"status":429}`},
		// The terms of a code this device cannot use have nothing to confirm.
		{false, http.StatusOK, `{"code":"SARA","can_use":false,"reason":"paused"}`, `{"ok":false,"preview":{"can_use":false,"code":"SARA","reason":"paused"}}`},
	} {
		b.creators = func(string) (int, string) { return one.status, one.body }
		out, err := ag.ApplyCode(ctx, "SARA", one.yes)
		if err != nil || asJSON(t, out) != one.want {
			t.Errorf("got %s, %v, want %s", asJSON(t, out), err, one.want)
		}
		if _, redeemed := b.calls(); redeemed != nil {
			t.Errorf("a refused creator's code went on to billing/redeem: %q", redeemed)
		}
	}
	b.down.Store(true)
	if out, err := ag.ApplyCode(ctx, "SARA", false); err == nil {
		t.Fatalf("with no answer: %v", out)
	}
}

func TestTheCodeInUse(t *testing.T) {
	now := time.Date(2027, 1, 10, 0, 0, 0, 0, time.UTC)
	const gift, bought = `"gift":{"bytes_per_day":5,"until":"2027-01-30T10:00:00Z"}`, `"pct":30,"open_until":"2027-01-20T00:00:00Z"`
	for _, one := range []struct{ answer, want string }{
		{`{"mode":"on","codes":[{"code":"SARA",` + gift + `,"discount":{` + bought + `,"open":true,"used":false}},{"code":"OLD"}]}`,
			`{"code":"SARA","gift":{"bytes_per_day":5,"until":"2027-01-30T10:00:00Z"},"discount":{"pct":30,"open_until":"2027-01-20T00:00:00Z"}}`},
		{`{"mode":"on","codes":[{"code":"SARA","gift":null,"discount":{` + bought + `,"open":true,"used":true}}]}`, `{"code":"SARA"}`},
		{`{"mode":"on","codes":[{"code":"SARA","discount":{` + bought + `,"open":false,"used":false}}]}`, `{"code":"SARA"}`},
		{`{"mode":"on","codes":[{"code":"SARA","gift":{"bytes_per_day":5,"until":"2027-01-09T00:00:00Z"}}]}`, `{"code":"SARA"}`},
		// A code that was deleted has no name.
		{`{"mode":"on","codes":[{"code":null},{"code":"SARA"}]}`, `{"code":"SARA"}`},
		{`{"mode":"on","codes":[]}`, `null`},
		{`{"mode":"shadow","codes":[{"code":"SARA",` + gift + `}]}`, `null`},
		{`{"codes":[{"code":"SARA"}]}`, `null`},
	} {
		var answer codesAnswer
		if err := json.Unmarshal([]byte(one.answer), &answer); err != nil {
			t.Fatal(err)
		}
		if got := asJSON(t, answer.yours(now)); got != one.want {
			t.Errorf("%s\n got %s\nwant %s", one.answer, got, one.want)
		}
	}
	var none *codesAnswer
	if none.yours(now) != nil {
		t.Error("no answer names a code")
	}
}

func TestTheRedeemCommandsParams(t *testing.T) {
	for _, one := range []struct {
		args []string
		want string
	}{
		{[]string{" SARA "}, `{"code":"SARA"}`},
		{[]string{"SARA", "--yes"}, `{"code":"SARA","yes":true}`},
		{[]string{"--yes", "SARA"}, `{"code":"SARA","yes":true}`},
	} {
		if got, err := CodeParams(one.args); err != nil || got != one.want {
			t.Errorf("%q: %s, %v, want %s", one.args, got, err, one.want)
		}
	}
	for _, args := range [][]string{nil, {""}, {"--yes"}, {"SARA", "MONA"}, {"SARA", "--no"}, {"-x"}} {
		if got, err := CodeParams(args); err == nil {
			t.Errorf("%q gave %s, want an error", args, got)
		}
	}
}
