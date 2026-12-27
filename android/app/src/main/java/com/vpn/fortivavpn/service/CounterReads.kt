// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn.service

/**
 * Whether what the core's byte counters say may be handed to the app
 * (V2RayServiceManager reads them).
 *
 * The core leaves every counter that is 0 out of its answer. Until a first
 * byte is counted the answer is empty, and a core that counts nothing gives
 * the same empty answer. So an app's question gets no answer until then: a
 * heartbeat would rather be skipped than report a tunnel that carried
 * nothing.
 *
 * The read of a verify that gave up (AppConfig.TRAFFIC_VERIFY) is the
 * exception, because it asks whether anything came back (clients #591). It
 * gets 0 for an empty answer when the core's config has the counters on and
 * the last read of them worked. A read that failed is never 0.
 */
class CounterReads {
    @Volatile
    private var counting = false

    @Volatile
    private var seen = false

    @Volatile
    private var worked = false

    /** A new core starts. [counting]: its config has the outbound counters on. */
    fun started(counting: Boolean) {
        this.counting = counting
        seen = false
        worked = false
    }

    /** The core answered [raw]: the bytes of each door, none for an empty answer. */
    fun took(raw: String?): Map<Int, SessionMeter.Bytes> {
        worked = true
        if (raw.isNullOrBlank()) return emptyMap()
        seen = true
        return SessionMeter.parseTraffic(raw)
    }

    /** The core could not be asked. */
    fun failed() {
        worked = false
    }

    /** Whether a question may be answered. [verify]: a verify that gave up asks. */
    fun answers(verify: Boolean): Boolean = if (verify) worked && (seen || counting) else seen
}
