package com.olustiff.app.player

import android.content.Context
import android.media.AudioManager
import android.media.audiofx.Equalizer
import kotlin.math.ln
import com.olustiff.app.diag.Tanilama

/**
 * Ekolayzer: oynatıcının ses oturumuna bağlı Android [Equalizer] efekti.
 *
 * Bas ve tiz sürgüleri AYRI bir efekt değil, bantların üstüne eklenen ton
 * ayarı ([toneLevel]): bas alçak bantları, tiz yüksek bantları birlikte
 * kaydırıyor. Android'in BassBoost efekti yalnızca yükseltebiliyordu;
 * kullanıcı ortası "normal" olan, iki yöne giden bir bas istedi.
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
        /** Bas, milibel; 0 = normal, eksi kısar, artı yükseltir. */
        val bassMb: Int = 0,
        /** Tiz, milibel; 0 = normal. */
        val trebleMb: Int = 0
    )

    private var equalizer: Equalizer? = null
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
                    val level = toneLevel(
                        centerHz = eq.getCenterFreq(band.toShort()) / 1000,
                        bandMb = settings.bandLevels.getOrElse(band) { 0 },
                        bassMb = settings.bassMb,
                        trebleMb = settings.trebleMb
                    ).coerceIn(range[0].toInt(), range[1].toInt())
                    eq.setBandLevel(band.toShort(), level.toShort())
                }
                eq.enabled = settings.enabled
            } catch (e: Exception) {
                Tanilama.olay(TAG, "Ekolayzer ayarı uygulanamadı", e)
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
        return try {
            val eq = existing ?: run {
                val audio = context.getSystemService(AudioManager::class.java)
                val session = audio.generateAudioSessionId()
                Equalizer(0, session).also { temporary = it }
            }
            val range = eq.bandLevelRange
            mapOf(
                "supported" to true,
                "minLevel" to range[0].toInt(),
                "maxLevel" to range[1].toInt(),
                // Merkez frekans milihertz cinsinden geliyor.
                "centerFrequencies" to (0 until eq.numberOfBands).map { band ->
                    eq.getCenterFreq(band.toShort()) / 1000
                }
            )
        } catch (e: Exception) {
            Tanilama.olay(TAG, "Ekolayzer bilgisi alınamadı", e)
            mapOf("supported" to false)
        } finally {
            runCatching { temporary?.release() }
        }
    }

    fun release() {
        runCatching { equalizer?.release() }
        equalizer = null
    }

    companion object {
        private const val TAG = "OlustiffEkolayzer"

        /** Dart'ın SettingsStore'unun yazdığı anahtarlar ("flutter." önekiyle). */
        private const val KEY_ENABLED = "flutter.eq_enabled"
        private const val KEY_BANDS = "flutter.eq_bands"
        private const val KEY_BASS = "flutter.eq_bass_mb"
        private const val KEY_TREBLE = "flutter.eq_treble_mb"

        /**
         * Bandın son seviyesi: kullanıcının bant ayarı + bas + tiz.
         *
         * Bas, 100 Hz ve altında TAM, 1 kHz'e doğru logaritmik olarak sıfıra
         * iniyor (alçak raf). Tiz, 2 kHz'te sıfırdan 10 kHz ve üstünde TAM'a
         * çıkıyor (yüksek raf). Tipik 5 bantlı telefonda bas 60 Hz'i tam,
         * 230 Hz'i ~%64 etkiliyor; tiz 3,6 kHz'i ~%37, 14 kHz'i tam.
         */
        fun toneLevel(centerHz: Int, bandMb: Int, bassMb: Int, trebleMb: Int): Int {
            val hz = centerHz.coerceAtLeast(1).toDouble()
            val low = shelf(hz, from = 1000.0, to = 100.0)
            val high = shelf(hz, from = 2000.0, to = 10000.0)
            return (bandMb + bassMb * low + trebleMb * high).toInt()
        }

        /** [from]'da 0, [to]'da 1; arası logaritmik frekansta doğrusal. */
        private fun shelf(hz: Double, from: Double, to: Double): Double {
            val t = (ln(hz) - ln(from)) / (ln(to) - ln(from))
            return t.coerceIn(0.0, 1.0)
        }

        fun load(context: Context): Settings {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            return try {
                Settings(
                    enabled = prefs.getBoolean(KEY_ENABLED, false),
                    bandLevels = parseBands(prefs.getString(KEY_BANDS, null)),
                    // Flutter tamsayıları Long olarak saklıyor.
                    bassMb = prefs.getLong(KEY_BASS, 0L).toInt(),
                    trebleMb = prefs.getLong(KEY_TREBLE, 0L).toInt()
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
