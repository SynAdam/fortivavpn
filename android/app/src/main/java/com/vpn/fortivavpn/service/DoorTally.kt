package com.vpn.fortivavpn.service

/**
 * Bytes down each door carried since the core started, by the door's
 * position (SessionMeter.parseTraffic).
 *
 * Every read of the core's counters resets them, and three readers take
 * them: the app, the keeper while no activity shows the app
 * (KeeperJobService), and the session readings when the backend turned
 * them on. Each read adds what it took here, so the stats answer can say
 * how much the door in use carried, also while the app did not read it
 * (`in_use_down`, V2RayServiceManager.doorStatus). The app makes a door
 * the core moved to the first one to try only once it carried data
 * (clients #590).
 *
 * Counters only: no address, app or destination.
 */
class DoorTally {
    private val down = HashMap<Int, Long>()

    /** One read of the counters: what each door moved since the last. */
    @Synchronized
    fun add(reading: Map<Int, SessionMeter.Bytes>) {
        for ((index, bytes) in reading) {
            if (bytes.down > 0L) down[index] = (down[index] ?: 0L) + bytes.down
        }
    }

    /** Bytes down the door at [index] carried since the core started. */
    @Synchronized
    fun down(index: Int): Long = down[index] ?: 0L

    /** A new core: nothing carried yet. */
    @Synchronized
    fun clear() = down.clear()
}
