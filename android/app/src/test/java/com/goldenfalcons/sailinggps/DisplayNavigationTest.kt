package com.goldenfalcons.sailinggps
import org.junit.Assert.*
import org.junit.Test

class DisplayNavigationTest {
    @org.junit.Test fun lowerBoatAnchorLooksAheadInEveryHeading() {
        for (bearing in listOf(0.0, 90.0, 180.0, 270.0, 359.0, 1.0)) {
            val center = DisplayNavigation.followCenter(35.318, 139.467, bearing, 600.0, 100.0)
            org.junit.Assert.assertEquals(264.0, NavigationUtils.distanceMeters(35.318,139.467,center.first,center.second), 0.1)
            val delta = NavigationUtils.normalize180(NavigationUtils.bearingDegrees(35.318,139.467,center.first,center.second)-bearing)
            org.junit.Assert.assertEquals(0.0, delta, 0.01)
        }
    }

    @Test fun projectedMarksAreGeodesicAndCrossDateline() {
        for (distance in 100..500 step 100) {
            val p = DisplayNavigation.destination(35.318, 139.467, 87.0, distance.toDouble())
            assertEquals(distance.toDouble(), NavigationUtils.distanceMeters(35.318,139.467,p.first,p.second), 0.001)
            assertEquals(87.0, NavigationUtils.bearingDegrees(35.318,139.467,p.first,p.second), 0.001)
        }
        val p = DisplayNavigation.destination(0.0,179.999,90.0,500.0)
        assertTrue(p.second < -179.0)
        assertEquals(500.0, NavigationUtils.distanceMeters(0.0,179.999,p.first,p.second),0.001)
    }
    @Test fun scaleKeeps200MetersInOneCentimeter() {
        for (latitude in listOf(0.0,35.318,70.0)) {
            val zoom = DisplayNavigation.zoom(latitude, 400.0/2.54)
            val metersPerPixel = 156543.033928 * kotlin.math.cos(Math.toRadians(latitude)) / Math.pow(2.0,zoom)
            assertEquals(200.0, metersPerPixel * 400.0/2.54, 0.001)
        }
    }
    @Test fun keyboardCoordinateNotationAndLimits() {
        val lat = 35 + 17.9768 / 60
        val lon = 139 + 29.1562 / 60
        assertEquals(listOf("35","17.9768"), NavigationUtils.keyboardCoordinateParts(lat, 1))
        assertEquals(lat, NavigationUtils.keyboardCoordinateValue(listOf("35","17.9768"),"N",true,1)!!, 1e-12)
        assertEquals(-lon, NavigationUtils.keyboardCoordinateValue(listOf("139","29.1562"),"W",false,1)!!, 1e-12)
        assertEquals(-35.3, NavigationUtils.keyboardCoordinateValue(listOf("35.3"),"S",true,0)!!, 1e-12)
        assertEquals(35 + 18.0/60 + 0.25/3600, NavigationUtils.keyboardCoordinateValue(listOf("35","18","0.25"),"N",true,2)!!, 1e-12)
        assertNull(NavigationUtils.keyboardCoordinateValue(listOf("90","0.0001"),"N",true,1))
        assertNull(NavigationUtils.keyboardCoordinateValue(listOf("35","60"),"N",true,1))
        assertNull(NavigationUtils.keyboardCoordinateValue(listOf("35","18","60"),"N",true,2))
        assertNull(NavigationUtils.keyboardCoordinateValue(listOf("35.2"),"E",true,0))
        assertNull(NavigationUtils.keyboardCoordinateValue(listOf("NaN"),"N",true,0))
    }
    @Test fun distanceUnits() {
        assertTrue(DisplayNavigation.distance(999.0,true).endsWith(" m"))
        assertTrue(DisplayNavigation.distance(1000.0,true).endsWith(" km"))
        assertTrue(DisplayNavigation.distance(1852.0,false).endsWith(" nm"))
    }
}
