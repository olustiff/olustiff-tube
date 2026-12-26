package com.olustiff.app.update

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.olustiff.app.Lang
import com.olustiff.app.diag.Tanilama
import com.olustiff.app.player.PlayerHolder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream

/**
 * Uygulamanın kendini güncellemesi: APK'yı indirir ve [PackageInstaller]
 * oturumuyla kurar.
 *
 * Eskiden APK, Android'in kurulum ekranına verilirdi (ACTION_VIEW) ve
 * kullanıcı her güncellemede bir kez daha "Güncelle"ye basardı. Android 12
 * (API 31) ve sonrasında bir uygulama KENDİ güncellemesini onay sormadan
 * kurabiliyor: kurulum izni + UPDATE_PACKAGES_WITHOUT_USER_ACTION +
 * setRequireUserAction(NOT_REQUIRED) + yeterince yeni targetSdk. Sistem yine
 * de onay isterse (eski Android, başka bir mağazanın güncelleme sahipliği,
 * hız sınırı) [UpdateStatusReceiver] Android'in ekranını açar.
 *
 * Aktiviteden BAĞIMSIZ bir nesne: "otomatik güncelle" açıkken kurulum,
 * kullanıcı uygulamadan çıktıktan ve müzik durduktan sonra yapılıyor; o
 * sırada aktivite çoktan yok olmuş olabilir.
 */
object SelfUpdater {

    private const val TAG = "Guncelleme"

    /** Uygulamanın kendi (Flutter dışı) güncelleme bayrakları. */
    private const val PREFS = "olustiff_update"
    private const val KEY_INSTALLING = "installing_version"
    private const val KEY_INTERACTIVE = "installing_interactive"
    private const val KEY_AUTO_FAILED = "auto_failed_version"

    /** Ayarlar ekranındaki "otomatik güncelle" (Flutter tercih dosyasında). */
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val KEY_AUTO = "flutter.update_auto"

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val client = OkHttpClient.Builder().build()

    /** İlerleme ve kurulum sonucu Flutter'a bu yoldan gider (yoksa null). */
    @Volatile
    var events: ((Map<String, Any?>) -> Unit)? = null

    /** Ana aktivite ekranda mı (MainActivity onStart/onStop). */
    @Volatile
    var activityVisible: Boolean = false
        set(value) {
            field = value
            if (!value) maybeInstallPending()
        }

    private var appContext: Context? = null
    private var pendingApk: File? = null
    private var pendingVersion: String? = null
    private var waitJob: Job? = null

    fun init(context: Context) {
        if (appContext == null) appContext = context.applicationContext
    }

    /** Bu cihazda güncelleme onay sormadan kurulabilir mi. */
    val silentSupported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    fun autoEnabled(context: Context): Boolean =
        context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_AUTO, false)

    /** Ağ ölçülü mü (mobil veri, paylaşılan erişim noktası). */
    fun isMetered(context: Context): Boolean =
        context.getSystemService(ConnectivityManager::class.java)
            ?.isActiveNetworkMetered ?: true

    // ---------------------------------------------------------------- indirme

    fun updatesDir(context: Context) = File(context.cacheDir, "updates")

    fun installedVersion(context: Context): String? = try {
        context.packageManager.getPackageInfo(context.packageName, 0).versionName
    } catch (e: Exception) {
        null
    }

    /** "1.2.10" > "1.2.9"; metin kıyası yanlış sonuç verir. */
    fun isNewer(candidate: String, current: String): Boolean {
        fun parse(v: String) = v.split('.', '+', '-').map { it.toIntOrNull() ?: 0 }
        val a = parse(candidate)
        val b = parse(current)
        for (i in 0 until maxOf(a.size, b.size)) {
            val x = a.getOrElse(i) { 0 }
            val y = b.getOrElse(i) { 0 }
            if (x != y) return x > y
        }
        return false
    }

    /** Kurulu sürümden yeni OLMAYAN indirmeleri siler. */
    fun cleanupDownloads(context: Context) {
        val dir = updatesDir(context)
        if (!dir.isDirectory) return
        val installed = installedVersion(context) ?: return
        dir.listFiles()?.forEach { file ->
            val version = file.name
                .removePrefix("olustiff-")
                .removeSuffix(".part")
                .removeSuffix(".apk")
            if (!isNewer(version, installed)) file.delete()
        }
    }

    /** Bu sürüm eksiksiz inmişse dosyası, yoksa null. */
    fun downloaded(context: Context, version: String, expectedSize: Long): File? {
        val target = File(updatesDir(context), "olustiff-$version.apk")
        return target.takeIf {
            it.isFile && (expectedSize <= 0L || it.length() == expectedSize)
        }
    }

    /** İndirir (ağ, çağıranın iş parçacığında). Zaten inmişse hemen döner. */
    fun download(context: Context, url: String, version: String, expectedSize: Long): File {
        downloaded(context, version, expectedSize)?.let {
            emit(mapOf("progress" to 1.0))
            return it
        }

        val dir = updatesDir(context).apply { mkdirs() }
        val target = File(dir, "olustiff-$version.apk")
        // Başka sürümlerin artıkları yer kaplamasın.
        dir.listFiles()?.forEach { if (it != target) it.delete() }

        // Yarım kalan indirme "tam" sanılmasın diye önce geçici ada yazılır.
        val part = File(dir, "olustiff-$version.apk.part")
        part.delete()
        client.newCall(Request.Builder().url(url).build()).execute().use { response ->
            if (!response.isSuccessful) {
                throw IllegalStateException(Lang.tr("İndirilemedi (HTTP ${response.code})", "Download failed (HTTP ${response.code})"))
            }
            val body = response.body ?: throw IllegalStateException(Lang.tr("Boş yanıt", "Empty response"))
            val total = body.contentLength()
            var written = 0L
            var lastSent = -1
            body.byteStream().use { input ->
                FileOutputStream(part).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read == -1) break
                        output.write(buffer, 0, read)
                        written += read
                        if (total > 0) {
                            val percent = (written * 100 / total).toInt()
                            if (percent != lastSent) {
                                lastSent = percent
                                emit(mapOf("progress" to written.toDouble() / total))
                            }
                        }
                    }
                }
            }
        }
        if (expectedSize > 0L && part.length() != expectedSize) {
            part.delete()
            throw IllegalStateException(Lang.tr("İndirme eksik kaldı", "The download was incomplete"))
        }
        if (!part.renameTo(target)) {
            throw IllegalStateException(Lang.tr("İndirilen dosya taşınamadı", "Couldn't move the downloaded file"))
        }
        return target
    }

    // ---------------------------------------------------------------- kurulum

    /**
     * Kurulumu başlatır.
     *
     * [interactive]: kullanıcı "Güncelle"ye bastı. Sistem onay isterse
     * Android'in ekranı açılır; güncelleme bitince "açmak için dokun"
     * bildirimi öne çıkar. Otomatik kurulumda (false) onay gerekirse HİÇBİR
     * şey gösterilmez — kullanıcı başka bir uygulamadayken ekrana kurulum
     * penceresi fırlamasın; uygulama açılınca güncelleme penceresi çıkar.
     */
    fun install(context: Context, apk: File, version: String, interactive: Boolean) {
        val app = context.applicationContext
        val installer = app.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(app.packageName)
            setSize(apk.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
        }

        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                apk.inputStream().use { input ->
                    session.openWrite("base.apk", 0, apk.length()).use { output ->
                        input.copyTo(output, 64 * 1024)
                        session.fsync(output)
                    }
                }

                // Süreç kurulum sırasında öldürülüyor; güncellemenin BİZDEN
                // geldiğini yeni süreç bu bayraktan anlıyor (bkz.
                // UpdatedReceiver) — adb ya da elle kurulumda bildirim çıkmasın.
                app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                    .putString(KEY_INSTALLING, version)
                    .putBoolean(KEY_INTERACTIVE, interactive)
                    .commit()

                val status = Intent(app, UpdateStatusReceiver::class.java)
                    .putExtra(UpdateStatusReceiver.EXTRA_INTERACTIVE, interactive)
                    .putExtra(UpdateStatusReceiver.EXTRA_VERSION, version)
                // Sistem sonucu bu niyete ekleyerek gönderiyor: değiştirilebilir
                // olmalı (Android 12+ açıkça istiyor).
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                val pending = PendingIntent.getBroadcast(app, sessionId, status, flags)
                session.commit(pending.intentSender)
            }
            Tanilama.olay(TAG, "Kurulum başlatıldı ($version, ${if (interactive) "kullanıcı" else "otomatik"})")
        } catch (e: Exception) {
            runCatching { installer.abandonSession(sessionId) }
            clearInstalling(app)
            throw e
        }
    }

    fun clearInstalling(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .remove(KEY_INSTALLING).remove(KEY_INTERACTIVE).apply()
    }

    /** Güncelleme kurulduktan sonra: bizden mi geldi, kullanıcı mı başlattı. */
    fun takeInstalled(context: Context): Pair<String, Boolean>? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val version = prefs.getString(KEY_INSTALLING, null) ?: return null
        val interactive = prefs.getBoolean(KEY_INTERACTIVE, true)
        clearInstalling(context)
        return version to interactive
    }

    /**
     * [UpdateStatusReceiver]'dan: kurulum başarısız ya da iptal edildi.
     *
     * Otomatik kurulum olmadıysa bu sürüm bir daha KENDİLİĞİNDEN denenmez:
     * Play Koruma yeni bir APK'yı ilk gördüğünde "taransın mı" diye soruyor
     * ve bu pencere kullanıcı başka yerdeyken ekrana çıkıyor. Kullanıcı
     * "yükleme" dediyse her çıkışta tekrar sormak taciz olurdu; sonraki
     * açılışta güncelleme penceresiyle sorulur.
     */
    fun onInstallFailed(context: Context, message: String?, version: String?, interactive: Boolean) {
        clearInstalling(context)
        if (!interactive && version != null) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString(KEY_AUTO_FAILED, version).apply()
        }
        emit(mapOf("status" to "failed", "message" to message))
    }

    /** Bu sürüm kendiliğinden kurulmayı denedi ve olmadı mı. */
    fun autoFailed(context: Context, version: String): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_AUTO_FAILED, null) == version

    // ------------------------------------------------- otomatik (arka planda)

    /**
     * İndirilmiş güncellemeyi, kullanıcı uygulamadan çıktığında ve hiçbir şey
     * çalmıyorken kurar. Kurulum süreci yeniden başlatıyor: müzik dinlerken
     * ya da ekrandayken kurulursa kesilir.
     */
    fun installWhenIdle(context: Context, apk: File, version: String) {
        init(context)
        if (!silentSupported) return
        pendingApk = apk
        pendingVersion = version
        maybeInstallPending()
        if (waitJob?.isActive != true) {
            // Arka planda çalarken müzik durduğunda haber veren bir olay yok;
            // yarım dakikada bir bakmak yeterli ve ucuz. Süreç ölürse dosya
            // önbellekte kalır, sonraki açılışta kaldığı yerden devam edilir.
            waitJob = scope.launch {
                while (isActive && pendingApk != null) {
                    delay(30_000)
                    maybeInstallPending()
                }
            }
        }
    }

    fun cancelPending() {
        pendingApk = null
        pendingVersion = null
        waitJob?.cancel()
        waitJob = null
    }

    private fun maybeInstallPending() {
        val context = appContext ?: return
        val apk = pendingApk ?: return
        val version = pendingVersion ?: return
        if (activityVisible || PlayerHolder.isPlaying()) return
        if (!autoEnabled(context) || !apk.isFile) {
            cancelPending()
            return
        }
        cancelPending()
        scope.launch {
            try {
                withContext(Dispatchers.IO) { install(context, apk, version, interactive = false) }
            } catch (e: Exception) {
                Tanilama.olay(TAG, "Otomatik kurulum başlatılamadı", e)
            }
        }
    }

    private fun emit(event: Map<String, Any?>) {
        mainHandler.post { events?.invoke(event) }
    }
}
