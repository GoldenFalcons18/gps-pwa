package com.goldenfalcons.sailinggps

import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MapOperationsParityTest {
    @Test fun mapCoordinateCopyHasTheSameFormatInEveryDeviceLanguage() {
        val original = Locale.getDefault()
        try {
            for (locale in listOf(Locale.JAPAN, Locale.FRANCE, Locale.forLanguageTag("ar"))) {
                Locale.setDefault(locale)
                val latitude = NavigationUtils.formatDm(0.019, true)
                val longitude = NavigationUtils.formatDm(-0.069, false)
                assertEquals("0°1.1400′N, 0°4.1400′W", "$latitude, $longitude")
                assertEquals("1°0.0000′S", NavigationUtils.formatDm(-0.9999999, true))
                assertEquals("—", NavigationUtils.formatDm(Double.NaN, true))
            }
        } finally {
            Locale.setDefault(original)
        }
    }

    @Test fun waypointLongPressUsesTheIPhoneOpenFreeMapRadius() {
        assertTrue(NavigationUtils.isWaypointPressHit(0.0))
        assertTrue(NavigationUtils.isWaypointPressHit(54.999))
        assertFalse(NavigationUtils.isWaypointPressHit(55.0))
        assertFalse(NavigationUtils.isWaypointPressHit(56.0))
        assertFalse(NavigationUtils.isWaypointPressHit(Double.NaN))
    }
}
