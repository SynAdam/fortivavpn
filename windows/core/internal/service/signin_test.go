package service

import "testing"

func TestSignInCheck(t *testing.T) {
	const (
		pbtPowerStatusChange = 0xA // PBT_APMPOWERSTATUSCHANGE
		wtsSessionLock       = 0x7 // WTS_SESSION_LOCK
		wtsSessionLogon      = 0x5 // WTS_SESSION_LOGON
		controlStop          = 0x1 // SERVICE_CONTROL_STOP
	)
	for _, tc := range []struct {
		name       string
		ctl, event uint32
		want       string
	}{
		{"suspend", controlPowerEvent, pbtSuspend, whySuspend},
		{"resume from sleep", controlPowerEvent, pbtResumeSuspend, whyResume},
		{"resume on its own", controlPowerEvent, pbtResumeAutomatic, whyResume},
		{"sign-out", controlSessionChange, wtsSessionLogoff, whySignOut},
		{"battery change", controlPowerEvent, pbtPowerStatusChange, ""},
		{"screen locked", controlSessionChange, wtsSessionLock, ""},
		{"sign-in", controlSessionChange, wtsSessionLogon, ""},
		// The session code for a lock is the power code for a resume:
		// only the control tells them apart.
		{"lock is no resume", controlSessionChange, pbtResumeSuspend, ""},
		{"logoff code as a power event", controlPowerEvent, wtsSessionLogoff, ""},
		{"stop", controlStop, 0, ""},
	} {
		why, ok := signInCheck(tc.ctl, tc.event)
		if why != tc.want || ok != (tc.want != "") {
			t.Errorf("%s: got %q, %v; want %q", tc.name, why, ok, tc.want)
		}
	}
}

func TestOnlyASignOutIsCheckedAgain(t *testing.T) {
	if n := len(signInWaits(whySuspend)); n != 1 {
		t.Errorf("a suspend is checked %d times, want once", n)
	}
	if n := len(signInWaits(whyResume)); n != 1 {
		t.Errorf("a resume is checked %d times, want once", n)
	}
	waits := signInWaits(whySignOut)
	if len(waits) < 2 || waits[0] != 0 {
		t.Errorf("a sign-out is checked at once and again later, got %v", waits)
	}
}
