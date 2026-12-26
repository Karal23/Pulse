package cc.pulsemonitor.pulse

import org.junit.Assert.assertEquals
import org.junit.Test

class ReadingsTest {
    @Test
    fun resourceAndTrafficUnits() {
        assertEquals("33 核", capacityLabel("cpu", 33.0))
        assertEquals("1 GB", capacityLabel("memory", 1024.0))
        assertEquals("1.4 TB", capacityLabel("disk", 1_436_160.0))
        assertEquals("2.6 GB", bytes(2.649 * 1024 * 1024 * 1024))
        assertEquals("2.6 GB", bytes(2_640_000_000.0, 1000))
        assertEquals("9.55 KB/s", speed(9779.2))
        assertEquals("—", speed(null))
        assertEquals("0 B", bytes(0.0))
        assertEquals("<1%", percent(0.1))
        assertEquals("<0.1%", percent(0.01, 1))
    }

    @Test
    fun decimalRoundingMatchesTheIosDisplay() {
        assertEquals("2.6", decimal(2.65))
        assertEquals("2.8", decimal(2.75))
        assertEquals("38%", percent(38.5))
        assertEquals("2.6 GB", bytes(80.0 * 1073741824 - 83054370000.0))
    }

    @Test
    fun aLostIntervalNeverDisplaysAStaleDelay() {
        assertEquals("全丢包", latencyText(46.0, 100.0, true))
        assertEquals("全丢包", latencyText(null, 100.0))
        assertEquals("—", latencyText(null, null))
        assertEquals("13 ms", latencyText(13.0, 0.0))
        assertEquals("↗ 92 ms", latencyText(92.0, 8.0, true))
    }

    @Test
    fun cursorSelectsTheNearestReportAcrossGaps() {
        val dates = listOf(200.0, 210.0, 300.0)
        assertEquals(0, sampleIndex(-.3f, 3, dates))
        assertEquals(1, sampleIndex(.08f, 3, dates))
        assertEquals(1, sampleIndex(.5f, 3, dates))
        assertEquals(2, sampleIndex(.56f, 3, dates))
        assertEquals(2, sampleIndex(2f, 3, dates))
        assertEquals(1, sampleIndex(.5f, 3, emptyList()))
        assertEquals(0, sampleIndex(.25f, 3, listOf(0.0, 1.0, 2.0)))
        assertEquals(0, sampleIndex(.5f, 1, listOf(600.0)))
    }

    @Test
    fun missingAndTinyNetworkShares() {
        assertEquals(null, rateShare(null, 100.0))
        assertEquals(null, rateShare(0.0, 0.0))
        assertEquals("<0.1%", percent(rateShare(54.0, 700000.0), 1))
        assertEquals("49.6%", percent(rateShare(496.0, 1000.0), 1))
    }

    @Test
    fun localTimeUsesTheBillingTimeZone() {
        assertEquals("1970-01-01 08:00:00", timeText(0.0, "yyyy-MM-dd HH:mm:ss"))
        assertEquals("—", timeText(null))
    }
}
