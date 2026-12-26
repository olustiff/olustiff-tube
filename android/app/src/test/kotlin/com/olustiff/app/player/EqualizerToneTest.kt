package com.olustiff.app.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EqualizerToneTest {

    private fun level(hz: Int, band: Int = 0, bass: Int = 0, treble: Int = 0) =
        EqualizerEffect.toneLevel(hz, band, bass, treble)

    @Test
    fun ortadaHerSeyNormal() {
        for (hz in listOf(60, 230, 910, 3600, 14000)) assertEquals(300, level(hz, band = 300))
    }

    @Test
    fun bas_alcakBantlariTamEtkiler_ortalariHicEtkilemez() {
        assertEquals(600, level(60, bass = 600))
        assertEquals(0, level(1000, bass = 600))
        assertEquals(0, level(14000, bass = 600))
        val mid = level(230, bass = 600)
        assertTrue("230 Hz kısmen etkilenmeli: $mid", mid in 300..450)
    }

    @Test
    fun bas_eksiyeKisar() {
        assertEquals(-500, level(60, bass = -500))
    }

    @Test
    fun tiz_yuksekBantlariEtkiler_basiEtkilemez() {
        assertEquals(800, level(14000, treble = 800))
        assertEquals(0, level(60, treble = 800))
        assertEquals(0, level(910, treble = 800))
        val presence = level(3600, treble = 800)
        assertTrue("3,6 kHz kısmen etkilenmeli: $presence", presence in 200..400)
    }

    @Test
    fun bantAyariIleToplanir() {
        assertEquals(100, level(60, band = 600, bass = -500))
    }
}
