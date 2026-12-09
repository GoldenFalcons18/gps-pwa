package com.goldenfalcons.sailinggps

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class StartLineMathTest {
    @Test
    fun distanceFollowsIphoneUnitsAndMissingFixIsNotZero() {
        assertEquals("—", StartLineMath.formatDistance(null, true))
        assertEquals("900 m", StartLineMath.formatDistance(900.0, true))
        assertEquals("1.25 km", StartLineMath.formatDistance(1250.0, true))
        assertEquals("1.00 nm  ·  1852 m", StartLineMath.formatDistance(1852.0, false))
    }

    @Test fun distanceToSegmentAndBeyondEndpoints() {
        val west = StartLineCoordinate(0.0, 0.0)
        val east = StartLineCoordinate(0.0, 0.01)
        val midpoint = StartLineCoordinate(0.001, 0.005)
        assertEquals(111.2, StartLineMath.distanceMeters(midpoint, west, east)!!, 1.0)
        val beyond = StartLineCoordinate(0.0, -0.001)
        assertEquals(111.2, StartLineMath.distanceMeters(beyond, west, east)!!, 1.0)
    }

    @Test fun missingInvalidAndCountdown() {
        val boat = StartLineCoordinate(35.0, 139.0)
        assertNull(StartLineMath.distanceMeters(boat, null, boat))
        assertNull(StartLineMath.distanceMeters(boat, boat, StartLineCoordinate(91.0, 0.0)))
        assertEquals("05:00", StartLineMath.countdown(300.0))
        assertEquals("00:01", StartLineMath.countdown(0.1))
        assertEquals(120L, StartLineMath.alignRemainingToNearestMinute(121.0))
        assertEquals(120L, StartLineMath.alignRemainingToNearestMinute(149.0))
        assertEquals(180L, StartLineMath.alignRemainingToNearestMinute(151.0))
        assertEquals(0L, StartLineMath.alignRemainingToNearestMinute(29.0))
        assertEquals(60L, StartLineMath.alignRemainingToNearestMinute(31.0))
    }
}
