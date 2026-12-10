package com.goldenfalcons.sailinggps

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.w3c.dom.Element

class GpxExporterTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun selectedTrackWritesStandardPointsAndKeepsSpeedInExtension() {
        val selected = temp.newFile("selected.csv")
        selected.writeText("1700000000123,0.01,0.02,4,7.5,,2.25,90\n1700000001456,0.03,0.04,4,,,,\n")
        temp.newFile("other.csv").writeText("1700000000123,1.0,1.0,4,5,,9,90\n")
        val output = temp.newFile("selected.gpx")
        GpxExporter.writeTrack(output, emptyList(), selected)
        val doc = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }.newDocumentBuilder().parse(output)
        val gpx = "http://www.topografix.com/GPX/1/1"
        val tpx = "http://www.garmin.com/xmlschemas/TrackPointExtension/v2"
        assertEquals("1.1", doc.documentElement.getAttribute("version"))
        assertEquals(0, doc.getElementsByTagNameNS(gpx, "speed").length)
        assertEquals("selected", doc.getElementsByTagNameNS(gpx, "name").item(0).textContent)
        val points = doc.getElementsByTagNameNS(gpx, "trkpt")
        assertEquals(2, points.length)
        val first = points.item(0) as Element
        val second = points.item(1) as Element
        assertEquals("0.01", first.getAttribute("lat"))
        assertEquals("0.02", first.getAttribute("lon"))
        assertEquals("0.03", second.getAttribute("lat"))
        assertEquals("0.04", second.getAttribute("lon"))
        assertEquals("7.5", first.getElementsByTagNameNS(gpx, "ele").item(0).textContent)
        assertEquals(0, second.getElementsByTagNameNS(gpx, "ele").length)
        assertEquals("2023-11-14T22:13:20.123Z", first.getElementsByTagNameNS(gpx, "time").item(0).textContent)
        assertEquals("2023-11-14T22:13:21.456Z", second.getElementsByTagNameNS(gpx, "time").item(0).textContent)
        assertEquals("2.25", first.getElementsByTagNameNS(tpx, "speed").item(0).textContent)
        assertEquals(0, second.getElementsByTagNameNS(tpx, "speed").length)
    }
}
