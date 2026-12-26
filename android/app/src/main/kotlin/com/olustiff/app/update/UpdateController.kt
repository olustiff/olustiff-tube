package com.olustiff.app.update

import android.content.Context
import android.os.Build
import com.olustiff.app.Lang
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Uygulama içi güncellemenin Flutter kanalı. İşin kendisi [SelfUpdater]'da:
 * o, aktivite kapansa da yaşayan süreç geneli bir nesne.
 */
class UpdateController(
    private val context: Context,
    channel: MethodChannel,
    progressChannel: EventChannel
) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var progressSink: EventChannel.EventSink? = null

    init {
        SelfUpdater.init(context)
        channel.setMethodCallHandler { call, result -> handle(call, result) }
        progressChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                progressSink = events
            }

            override fun onCancel(arguments: Any?) {
                progressSink = null
            }
        })
        SelfUpdater.events = { event -> progressSink?.success(event) }

        // Kurulumdan sonra APK önbellekte kalıyor ve boşuna yer kaplıyordu.
        // Kurulmuş ya da eskimiş indirmeler açılışta silinir.
        scope.launch(Dispatchers.IO) { SelfUpdater.cleanupDownloads(context) }
    }

    /** Cihazın kullandığı mimari; sürüm dosyası buna göre seçilir. */
    private fun deviceAbi(): String = when {
        Build.SUPPORTED_ABIS.contains("arm64-v8a") -> "arm64"
        Build.SUPPORTED_ABIS.contains("armeabi-v7a") -> "arm32"
        Build.SUPPORTED_ABIS.contains("x86_64") -> "x64"
        else -> "universal"
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url")
        val version = call.argument<String>("version") ?: "yeni"
        val size = call.argument<Number>("sizeBytes")?.toLong() ?: 0L

        when (call.method) {
            // Kullanıcı "Güncelle"ye bastı: gerekirse indir, hemen kur.
            "downloadAndInstall" -> {
                if (url.isNullOrBlank()) {
                    result.error("BAD_ARGS", "url zorunlu", null)
                    return
                }
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) {
                            val apk = SelfUpdater.download(context, url, version, size)
                            SelfUpdater.install(context, apk, version, interactive = true)
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("UPDATE_FAILED", e.message ?: Lang.tr("İndirme başarısız", "Download failed"), null)
                    }
                }
            }

            // Açılışta, pencere göstermeden önce: güncellemeyi arka planda
            // indirir. Ölçülü ağda (mobil veri) kullanıcıya sormadan 20 MB
            // indirmiyoruz: "metered" döner, pencere eskisi gibi sorar.
            // Otomatik güncelleme açıksa kurulum, kullanıcı uygulamadan
            // çıkınca ve müzik durunca yapılır.
            "prepare" -> {
                if (url.isNullOrBlank()) {
                    result.error("BAD_ARGS", "url zorunlu", null)
                    return
                }
                scope.launch {
                    try {
                        val cached = SelfUpdater.downloaded(context, version, size)
                        if (cached == null && SelfUpdater.isMetered(context)) {
                            result.success(mapOf("status" to "metered"))
                            return@launch
                        }
                        val apk = cached ?: withContext(Dispatchers.IO) {
                            SelfUpdater.download(context, url, version, size)
                        }
                        val auto = SelfUpdater.silentSupported &&
                            SelfUpdater.autoEnabled(context) &&
                            !SelfUpdater.autoFailed(context, version)
                        if (auto) SelfUpdater.installWhenIdle(context, apk, version)
                        result.success(mapOf("status" to "ready", "autoInstall" to auto))
                    } catch (e: Exception) {
                        result.error("UPDATE_FAILED", e.message ?: Lang.tr("İndirme başarısız", "Download failed"), null)
                    }
                }
            }

            "setAutoUpdate" -> {
                if (call.argument<Boolean>("enabled") != true) SelfUpdater.cancelPending()
                result.success(null)
            }

            "updateInfo" -> result.success(
                mapOf(
                    "silentSupported" to SelfUpdater.silentSupported,
                    "abi" to deviceAbi()
                )
            )

            // Sürüm dosyaları işlemci mimarisine göre ayrı yayınlanıyor:
            // hepsini tek APK'da taşımak indirmeyi ~2,5 katına çıkarıyordu.
            "deviceAbi" -> result.success(deviceAbi())

            else -> result.notImplemented()
        }
    }

    /** Cihaz "bilinmeyen kaynak" kurulumuna izin veriyor mu. */
    fun canInstallPackages(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            context.packageManager.canRequestPackageInstalls()

    fun dispose() {
        scope.cancel()
        SelfUpdater.events = null
        progressSink = null
    }

    companion object {
        const val CHANNEL = "olustiff/update"
        const val PROGRESS_CHANNEL = "olustiff/update_progress"
    }
}
