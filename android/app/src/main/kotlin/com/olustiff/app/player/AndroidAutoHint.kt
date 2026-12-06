package com.olustiff.app.player

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.olustiff.app.diag.Tanilama

/**
 * "Android Auto'da görünmüyor" sorununa tek seferlik yardım.
 *
 * Android Auto, Play Store dışından kurulan uygulamaları araba ekranında
 * GİZLİYOR. Kullanıcı Android Auto'nun geliştirici ayarlarında "Bilinmeyen
 * kaynaklar"ı açmadıkça uygulama listede hiç çıkmaz ve bunu kimse sürüm
 * notundan okumuyor: "arabada çalışmıyor" sanılıyor.
 *
 * Nasıl anlıyoruz:
 * - Telefon Android Auto'ya bağlı mı: Android Auto'nun herkese açık
 *   bağlantı kaydı (androidx.car.app'in CarConnection'ı da bunu okuyor;
 *   kütüphaneyi yalnızca bu sorgu için eklemiyoruz).
 * - Android Auto bizi gördü mü: kitaplığımızın kökünü isterse
 *   ([markSeen], PlaybackService.onGetLibraryRoot) ayar zaten açık demektir.
 *
 * Bağlıyken bizi hiç istemediyse yardım "bekliyor" olur; kullanıcı
 * uygulamayı açınca bir kez gösterilir. Bir kez görülen ya da ayarı açılmış
 * kullanıcıya bir daha gösterilmez.
 */
object AndroidAutoHint {
    private const val TAG = "OlustiffAutoHint"

    const val GEARHEAD = "com.google.android.projection.gearhead"

    private const val PREFS = "olustiff_android_auto"
    private const val KEY_SEEN = "seen"
    private const val KEY_PENDING = "pending"
    private const val KEY_SHOWN = "shown"

    // androidx.car.app.connection.CarConnection ile aynı değerler.
    private val CONNECTION_URI: Uri = Uri.Builder()
        .scheme("content")
        .authority("androidx.car.app.connection")
        .build()
    private const val CONNECTION_COLUMN = "CarConnectionState"
    private const val CONNECTION_PROJECTION = 2
    private const val ACTION_CONNECTION_UPDATED =
        "androidx.car.app.connection.action.CAR_CONNECTION_UPDATED"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Android Auto kitaplığımızı istedi: ayar açık, yardıma gerek yok. */
    fun markSeen(context: Context) {
        val p = prefs(context)
        if (p.getBoolean(KEY_SEEN, false)) return
        p.edit().putBoolean(KEY_SEEN, true).putBoolean(KEY_PENDING, false).apply()
        Tanilama.olay(TAG, "Android Auto uygulamayı gördü")
    }

    fun isInstalled(context: Context): Boolean = try {
        context.packageManager.getPackageInfo(GEARHEAD, 0)
        true
    } catch (e: Exception) {
        false
    }

    /** Telefon şu an Android Auto'ya bağlı mı. Sorgu kısa; ana iş parçacığında da sorun değil. */
    fun isProjecting(context: Context): Boolean = try {
        context.contentResolver.query(
            CONNECTION_URI, arrayOf(CONNECTION_COLUMN), null, null, null
        )?.use { cursor ->
            val column = cursor.getColumnIndex(CONNECTION_COLUMN)
            column >= 0 && cursor.moveToNext() && cursor.getInt(column) == CONNECTION_PROJECTION
        } ?: false
    } catch (e: Exception) {
        false
    }

    /** Bağlıysa ve Android Auto bizi henüz görmediyse yardımı beklemeye al. */
    fun check(context: Context) {
        val p = prefs(context)
        if (p.getBoolean(KEY_SEEN, false) || p.getBoolean(KEY_PENDING, false)) return
        if (!isProjecting(context)) return
        p.edit().putBoolean(KEY_PENDING, true).apply()
        Tanilama.olay(TAG, "Android Auto bağlı ama uygulama istenmedi: yardım bekliyor")
    }

    /** Uygulama açılınca sorulur: yardım penceresi gösterilsin mi. */
    fun shouldShow(context: Context): Boolean {
        check(context)
        val p = prefs(context)
        return p.getBoolean(KEY_PENDING, false) &&
            !p.getBoolean(KEY_SEEN, false) &&
            !p.getBoolean(KEY_SHOWN, false)
    }

    fun markShown(context: Context) {
        prefs(context).edit().putBoolean(KEY_SHOWN, true).apply()
    }

    /**
     * Çalarken (servis ayaktayken) arabaya bağlanılırsa haber al.
     * Bağlanma uygulama kapalıyken olursa, açılışta [shouldShow] yine yakalar.
     */
    fun register(context: Context): BroadcastReceiver {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                // Android Auto bağlanınca kitaplığı hemen istemeyebilir:
                // biraz bekleyip öyle karar ver.
                android.os.Handler(c.mainLooper).postDelayed({ check(c) }, 15_000)
            }
        }
        val filter = IntentFilter(ACTION_CONNECTION_UPDATED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(receiver, filter)
        }
        return receiver
    }

    /**
     * Android Auto ayarlarını açar. Ayar ekranının yeri sürümden sürüme
     * değişiyor; açılabilen ilkini dener, hiçbiri yoksa uygulama bilgisine
     * düşer. Hiçbir şey açılamazsa false.
     */
    fun openSettings(activity: Activity): Boolean {
        // Android Auto ayar ekranı bu iki eylemi dinliyor (telefonda
        // dumpsys ile görüldü: companion.settings.DefaultSettingsActivity).
        val candidates = listOfNotNull(
            Intent(Intent.ACTION_APPLICATION_PREFERENCES).setPackage(GEARHEAD),
            Intent("$GEARHEAD.SETTINGS").setPackage(GEARHEAD),
            activity.packageManager.getLaunchIntentForPackage(GEARHEAD),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$GEARHEAD"))
        )
        for (intent in candidates) {
            try {
                activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                Tanilama.olay(TAG, "Android Auto ayarı açıldı: ${intent.component ?: intent.action}")
                return true
            } catch (e: Exception) {
                // Sıradakini dene.
            }
        }
        return false
    }
}
