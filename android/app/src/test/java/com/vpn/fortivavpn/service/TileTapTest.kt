package com.vpn.fortivavpn.service

import android.service.quicksettings.Tile
import com.vpn.fortivavpn.service.QSTileService.Tap
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * What a tap on the quick settings tile does (QSTileService.tap). Android
 * can call onClick with no tile, and reading the tile's state then ended
 * the app.
 */
class TileTapTest {
    @Test
    fun withNoTileATapStartsWhenTheTunnelIsDown() {
        assertEquals(Tap.START, QSTileService.tap(null, running = false))
    }

    @Test
    fun withNoTileATapStopsWhenTheTunnelRuns() {
        assertEquals(Tap.STOP, QSTileService.tap(null, running = true))
    }

    @Test
    fun aTapOnAnActiveTileStops() {
        assertEquals(Tap.STOP, QSTileService.tap(Tile.STATE_ACTIVE, running = true))
        // The tile, not the tunnel, decides when there is one.
        assertEquals(Tap.STOP, QSTileService.tap(Tile.STATE_ACTIVE, running = false))
    }

    @Test
    fun aTapOnAnInactiveTileStarts() {
        assertEquals(Tap.START, QSTileService.tap(Tile.STATE_INACTIVE, running = false))
        assertEquals(Tap.START, QSTileService.tap(Tile.STATE_INACTIVE, running = true))
    }

    @Test
    fun aTapOnAnUnavailableTileDoesNothing() {
        assertEquals(Tap.NOTHING, QSTileService.tap(Tile.STATE_UNAVAILABLE, running = false))
        assertEquals(Tap.NOTHING, QSTileService.tap(Tile.STATE_UNAVAILABLE, running = true))
    }
}
