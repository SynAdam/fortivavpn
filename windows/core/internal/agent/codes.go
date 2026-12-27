package agent

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"
)

// keyShape is a Premium key as the backend writes it: four groups of four.
// It is never a creator's code (looksLikeKey in the app's code box).
var keyShape = regexp.MustCompile(`^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$`)

func looksLikeKey(code string) bool {
	return keyShape.MatchString(strings.ToUpper(strings.ReplaceAll(code, " ", "")))
}

// CodeParams are the params of the control call "redeem" for what was typed
// after the command: a code, and --yes once the person has seen the terms of
// a creator's code.
func CodeParams(args []string) (string, error) {
	var p struct {
		Code string `json:"code"`
		Yes  bool   `json:"yes,omitempty"`
	}
	for _, arg := range args {
		switch arg = strings.TrimSpace(arg); {
		case arg == "--yes":
			p.Yes = true
		case p.Code == "" && !strings.HasPrefix(arg, "-"):
			p.Code = arg
		default:
			return "", errors.New("redeem takes one code, and --yes")
		}
	}
	if p.Code == "" {
		return "", errors.New("redeem needs a code")
	}
	out, err := json.Marshal(p)
	return string(out), err
}

// ApplyCode is the control call "redeem", for a Premium key, a gift code or
// a creator's code, as the app's code box works. A creator's code is not
// applied until yes is set: the answer then has its terms in "preview", as
// the backend sent them, and "confirm" when this device can use it. It
// answers {"ok": true, "result": ...} once a code is applied, with "creator"
// for a creator's, and {"ok": false, "status", "detail", "reason"} for one
// the backend refused. The error is for no answer at all.
func (a *Agent) ApplyCode(ctx context.Context, code string, yes bool) (map[string]any, error) {
	if !looksLikeKey(code) {
		var out map[string]any
		var err error
		if yes {
			out, err = a.redeemCreator(ctx, code)
		} else {
			err = a.o.API.Get(ctx, a.codesPath()+"/"+url.PathEscape(code)+"/preview", &out, false)
		}
		switch {
		case notCreators(err):
			// A key, a gift code, or codes are off: sent on below.
		case err != nil:
			return refusedCode(err)
		case yes:
			return map[string]any{"ok": true, "creator": true, "result": out}, nil
		default:
			answer := map[string]any{"ok": false, "preview": out}
			if use, _ := out["can_use"].(bool); use {
				answer["confirm"] = "Not applied yet. To apply it, run the same command with --yes at the end."
			}
			return answer, nil
		}
	}
	out, err := a.Redeem(ctx, code)
	if err != nil {
		return refusedCode(err)
	}
	return map[string]any{"ok": true, "result": out}, nil
}

func (a *Agent) codesPath() string { return "/api/v1/devices/" + a.DeviceID() + "/codes" }

// redeemCreator applies a creator's code the person saw the terms of. Its
// gift changes the allowance, so the doors are fetched again, and the code
// in use is read again (readBilling).
func (a *Agent) redeemCreator(ctx context.Context, code string) (map[string]any, error) {
	var out map[string]any
	err := a.o.API.Post(ctx, a.codesPath()+"/redeem", map[string]any{"code": code, "source": "typed"}, &out, false)
	if err != nil {
		return nil, err
	}
	a.Refresh()
	a.readBilling(true)
	return out, nil
}

// refusedCode is the answer for a code the backend refused, or err when it
// did not answer.
func refusedCode(err error) (map[string]any, error) {
	var apiErr *APIError
	if !errors.As(err, &apiErr) {
		return nil, err
	}
	answer := map[string]any{"ok": false, "status": apiErr.Status, "detail": apiErr.Body}
	if reason := reasonOf(apiErr); reason != "" {
		answer["reason"] = reason
	}
	return answer, nil
}

// notCreators says whether the backend does not know the code as a
// creator's, or has creators' codes off (404).
func notCreators(err error) bool {
	var apiErr *APIError
	if !errors.As(err, &apiErr) {
		return false
	}
	reason := reasonOf(apiErr)
	return apiErr.Status == http.StatusNotFound || reason == "unknown_code" || reason == "invalid_code"
}

// reasonOf is the reason in a refusal's detail, or "".
func reasonOf(e *APIError) string {
	var body struct {
		Detail json.RawMessage `json:"detail"`
	}
	var detail struct {
		Reason word `json:"reason"`
	}
	if json.Unmarshal([]byte(e.Body), &body) == nil {
		_ = json.Unmarshal(body.Detail, &detail)
	}
	return string(detail.Reason)
}

// YourCode is the creator's code this device uses, with the backend's keys:
// its gift while it runs, and its discount while it can be bought.
type YourCode struct {
	Code     string        `json:"code"`
	Gift     *CodeGift     `json:"gift,omitempty"`
	Discount *CodeDiscount `json:"discount,omitempty"`
}

// CodeGift is the data a code adds each day, and until when.
type CodeGift struct {
	BytesPerDay int64     `json:"bytes_per_day"`
	Until       time.Time `json:"until"`
}

// CodeDiscount is the percent a code takes off Premium, and the last moment
// to buy with it.
type CodeDiscount struct {
	Percent   int       `json:"pct"`
	OpenUntil time.Time `json:"open_until"`
}

// codesAnswer is the backend's list of the codes this device used (GET
// /devices/{id}/codes), newest first. Only the mode "on" gives anything; in
// "shadow" the backend records a use and gives nothing.
type codesAnswer struct {
	Mode  string `json:"mode"`
	Codes []struct {
		Code word      `json:"code"`
		Gift *CodeGift `json:"gift"`
		// Open is false once the discount cannot be bought, and Used is true
		// once it was.
		Discount *struct {
			CodeDiscount
			Open bool `json:"open"`
			Used bool `json:"used"`
		} `json:"discount"`
	} `json:"codes"`
}

// yours is the newest code of the answer as it is at now, or nil.
func (c *codesAnswer) yours(now time.Time) *YourCode {
	if c == nil || c.Mode != "on" {
		return nil
	}
	for _, one := range c.Codes {
		if one.Code == "" {
			continue
		}
		out := &YourCode{Code: string(one.Code)}
		if g := one.Gift; g != nil && g.BytesPerDay > 0 && g.Until.After(now) {
			gift := *g
			out.Gift = &gift
		}
		if d := one.Discount; d != nil && d.Percent > 0 && d.Open && !d.Used && d.OpenUntil.After(now) {
			discount := d.CodeDiscount
			out.Discount = &discount
		}
		return out
	}
	return nil
}
