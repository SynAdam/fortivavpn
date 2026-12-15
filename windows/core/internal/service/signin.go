package service

import "time"

// Windows' codes for what the service checks the sign-ins after. They are
// written out here, not taken from golang.org/x/sys/windows, so that
// signInCheck is tested on every platform.
const (
	// controlPowerEvent and controlSessionChange are SERVICE_CONTROL_POWEREVENT
	// and SERVICE_CONTROL_SESSIONCHANGE.
	controlPowerEvent    = 0x0D
	controlSessionChange = 0x0E

	// pbtSuspend is PBT_APMSUSPEND: the PC is going to sleep or to
	// hibernate, which with Fast Startup is also how it shuts down.
	pbtSuspend = 0x4
	// pbtResumeSuspend and pbtResumeAutomatic are PBT_APMRESUMESUSPEND and
	// PBT_APMRESUMEAUTOMATIC: it is back, from sleep, hibernation or a
	// Fast Startup start.
	pbtResumeSuspend   = 0x7
	pbtResumeAutomatic = 0x12

	// wtsSessionLogoff is WTS_SESSION_LOGOFF: someone signed out.
	wtsSessionLogoff = 0x6
)

// The words signInCheck gives, which the core's log carries.
const (
	whySuspend = "suspend"
	whyResume  = "resume"
	whySignOut = "sign-out"
)

// signInCheck reports whether the service asks who is signed in after the
// control ctl with event, and names the event for the log.
//
// With Fast Startup, Windows signs everyone out and then suspends, so the
// suspend finds no one signed in. In case that check does not finish before
// the system hibernates, the resume on the next start finds no one either:
// it comes before the sign-in screen. Sleep keeps the person signed in, so
// neither check closes the tunnel then. A sign-out of the last person
// closes it too: the app went with them, and the next person to sign in
// would find a tunnel someone else left.
func signInCheck(ctl, event uint32) (why string, ok bool) {
	switch {
	case ctl == controlPowerEvent && event == pbtSuspend:
		return whySuspend, true
	case ctl == controlPowerEvent && (event == pbtResumeSuspend || event == pbtResumeAutomatic):
		return whyResume, true
	case ctl == controlSessionChange && event == wtsSessionLogoff:
		return whySignOut, true
	}
	return "", false
}

// signInWaits is how long to wait before each check after why. A suspend
// leaves no time to wait. A session that signs out can still hold its user
// for a moment after Windows reports the sign-out, so that check is made
// again later.
func signInWaits(why string) []time.Duration {
	if why == whySignOut {
		return []time.Duration{0, 3 * time.Second, 15 * time.Second}
	}
	return []time.Duration{0}
}
