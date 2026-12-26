package com.olustiff.app.player

import android.content.Context
import android.media.AudioManager
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import com.olustiff.app.diag.Tanilama

/**
 * Ekolayzer ve bas güçlendirme: oynatıcının ses oturumuna bağlı Android
 * efektleri ([Equalizer], [BassBoost]).
 *
 * Bant sayısı ve aralığı CİHAZA göre değişiyor (telefonların çoğu 5 bant,
 * ±15 dB); arayüz bunları [info] ile soruyor ve sürgüleri ona göre çiziyor.
 *
 * Ayarlar Flutter'ın SharedPreferences dosyasında duruyor ve oynatıcı
 * kurulurken buradan [load] ile okunuyor: Bluetooth ya da Android Auto
 * çalmayı Flutter hiç açılmadan başlatabiliyor, o zaman da uygulanmalı.
 */
class EqualizerEffect {

    data class Settings(
        val enabled: Boolean = false,
        /** Bant seviyeleri, milibel (100 mB = 1 dB), cihazın bant sırasıyla. */
        val bandLevels: List<Int> = emptyList(),
        /** Bas güçlendirme, 0–1000. */
        val bassStrength: Int = 0
    )

    private var equalizer: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var settings = Settings()

    /** Oynatıcının ses oturumu değiştikçe efektler yeniden kurulur. */
    fun attach(audioSessionId: Int) {
        release()
        if (audioSessionId == 0) return
        equalizer = try {
            Equalizer(0, audioSessionId)
        } catch (e: Exception) {
            // Bazı cihazlarda (özellikle TV kutuları) efekt yok; oynatma sürer.
            Tanilama.olay(TAG, "Ekolayzer kurulamadı", e)
            null
        }
        bassBoost = try {
            BassBoost(0, audioSessionId).takeIf { it.strengthSupported }
        } catch (e: Exception) {
            null
        }
        apply()
    }

    fun update(newSettings: Settings) {
        settings = newSettings
        apply()
    }

    private fun apply() {
        equalizer?.let { eq ->
            try {
                val range = eq.bandLevelRange
                for (band in 0 until eq.numberOfBands) {
                    val level = settings.bandLevels.getOrElse(band) { 0 }
                        .coerceIn(range[0].toInt(), range[1].toInt())
                    eq.setBandLevel(band.toShort(), level.toShort())
                }
                eq.enabled = settings.enabled
            } catch (e: Exception) {
                Tanilama.olay(TAG, "Ekolayzer ayarı uygulanamadı", e)
            }
        }
        bassBoost?.let { bass ->
            try {
                bass.setStrength(settings.bassStrength.coerceIn(0, 1000).toShort())
                bass.enabled = settings.enabled && settings.bassStrength > 0
            } catch (e: Exception) {
                Tanilama.olay(TAG, "Bas güçlendirme uygulanamadı", e)
            }
        }
    }

    /**
     * Cihazın ekolayzer bilgisi: arayüz sürgüleri buna göre çiziyor.
     * Oynatıcı henüz yoksa geçici bir oturumda sorulur.
     */
    fun info(context: Context): Map<String, Any?> {
        val existing = equalizer
        var temporary: Equalizer? = null
        var temporaryBass: BassBoost? = null
        return try {
            val eq = existing ?: run {
                val audio = context.getSystemService(AudioManager::class.java)
                val session = audio.generateAudioSessionId()
                temporaryBass = runCatching { BassBoost(0, session) }.getOrNull()
                Equalizer(0, session).also { temporary = it }
            }
            val bassSupported = bassBoost != null ||
                (temporaryBass?.strengthSupported == true)
            val range = eq.bandLevelRange
            mapOf(
                "supported" to true,
                "minLevel" to range[0].toInt(),
                "maxLevel" to range[1].toInt(),
                // Merkez frekans milihertz cinsinden geliyor.
                "centerFrequencies" to (0 until eq.numberOfBands).map { band ->
                    eq.getCenterFreq(band.toShort()) / 1000
                },
                "bassSupported" to bassSupported
            )
        } catch (e: Exception) {
            Tanilama.olay(TAG, "Ekolayzer bilgisi alınamadı", e)
            mapOf("supported" to false)
        } finally {
            runCatching { temporary?.release() }
            runCatching { temporaryBass?.release() }
        }
    }

    fun release() {
        runCatching { equalizer?.release() }
        runCatching { bassBoost?.release() }
        equalizer = null
        bassBoost = null
    }

    companion object {
        private const val TAG = "OlustiffEkolayzer"

        /** Dart'ın SettingsStore'unun yazdığı anahtarlar ("flutter." önekiyle). */
        private const val KEY_ENABLED = "flutter.eq_enabled"
        private const val KEY_BANDS = "flutter.eq_bands"
        private const val KEY_BASS = "flutter.eq_bass"

        fun load(context: Context): Settings {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            return try {
                Settings(
                    enabled = prefs.getBoolean(KEY_ENABLED, false),
                    bandLevels = parseBands(prefs.getString(KEY_BANDS, null)),
                    // Flutter tamsayıları Long olarak saklıyor.
                    bassStrength = prefs.getLong(KEY_BASS, 0L).toInt()
                )
            } catch (e: Exception) {
                Tanilama.olay(TAG, "Kayıtlı ekolayzer ayarı okunamadı", e)
                Settings()
            }
        }

        /** "300,0,-200" → [300, 0, -200]; bozuk değer 0 sayılır. */
        fun parseBands(text: String?): List<Int> =
            text?.split(',')?.filter { it.isNotBlank() }?.map { it.trim().toIntOrNull() ?: 0 }
                ?: emptyList()
    }
}
