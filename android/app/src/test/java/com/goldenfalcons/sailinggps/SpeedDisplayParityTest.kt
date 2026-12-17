package com.goldenfalcons.sailinggps

import org.junit.Assert.assertEquals
import org.junit.Test

class SpeedDisplayParityTest {
    @Test fun matchesReferenceUnitsAndOneDecimalBoundary() {
        val fixtures = listOf(0.0 to "0.0", 1.9 to "1.9", 12.3 to "12.3",
            99.94 to "99.9", 99.96 to "100.0", 100.0 to "100.0")
        for ((knots, expected) in fixtures) {
            assertEquals(expected, InstrumentSettings.speedText(knots / NavigationUtils.MPS_TO_KT, false))
            assertEquals(expected, InstrumentSettings.speedText(knots / 3.6, true))
        }
        assertEquals("19.4", InstrumentSettings.speedText(10.0, false))
        assertEquals("36.0", InstrumentSettings.speedText(10.0, true))
    }

    @Test fun missingSpeedAndLowSpeedCompensationAreDistinct() {
        for (unavailable in listOf(null, -1.0, Double.NaN, Double.POSITIVE_INFINITY)) {
            assertEquals("—", InstrumentSettings.speedText(unavailable, false))
        }
        assertEquals("0.0", InstrumentSettings.speedText(0.2, false, 0.5 / NavigationUtils.MPS_TO_KT))
        assertEquals("0.5", InstrumentSettings.speedText(0.5 / NavigationUtils.MPS_TO_KT, false, 0.5 / NavigationUtils.MPS_TO_KT))
    }
}
