package com.olustiff.app.update

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import com.olustiff.app.Lang
import com.olustiff.app.MainActivity
import com.olustiff.app.diag.Tanilama

/**
 * [SelfUpdater.install]'ın sonucu.
 *
 * Onay sormadan kurulum çoğu zaman bu alıcıya hiç ulaşmaz: başarılı kurulum
 * süreci öldürür. Buraya düşen asıl durumlar "sistem onay istiyor" ve "olmadı".
 */
class UpdateStatusReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        Tanilama.init(context)
        val interactive = intent.getBooleanExtra(EXTRA_INTERACTIVE, true)
        val version = intent.getStringExtra(EXTRA_VERSION)
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)

        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                Tanilama.olay(TAG, "Kurulum onay istiyor ($version, ${if (interactive) "gösteriliyor" else "otomatik, bekletiliyor"})")
                if (!interactive) {
                    // Kullanıcı başka yerdeyken kurulum penceresi açmıyoruz;
                    // oturum açık kalırsa boşuna yer tutar.
                    val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
                    if (sessionId != -1) {
                        runCatching { context.packageManager.packageInstaller.abandonSession(sessionId) }
                    }
                    SelfUpdater.onInstallFailed(context, null, version, interactive = false)
                    return
                }
                @Suppress("DEPRECATION")
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm != null) {
                    confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    runCatching { context.startActivity(confirm) }
                        .onFailure { SelfUpdater.onInstallFailed(context, it.message, version, interactive) }
                }
            }

            PackageInstaller.STATUS_SUCCESS ->
                Tanilama.olay(TAG, "Kurulum tamamlandı ($version)")

            else -> {
                // Kullanıcı Android'in ekranında "İptal" dediyse de buraya
                // düşülür (STATUS_FAILURE_ABORTED): hata değil, sessizce geç.
                Tanilama.olay(TAG, "Kurulum olmadı ($version, durum $status): $message")
                val shown = if (status == PackageInstaller.STATUS_FAILURE_ABORTED) null
                else message ?: Lang.tr("Güncelleme kurulamadı", "Could not install the update")
                SelfUpdater.onInstallFailed(context, shown, version, interactive)
            }
        }
    }

    companion object {
        private const val TAG = "Guncelleme"
        const val EXTRA_INTERACTIVE = "olustiff.update.interactive"
        const val EXTRA_VERSION = "olustiff.update.version"
    }
}

/**
 * Uygulama güncellendikten sonra yeni sürüm bu alıcıyla ayağa kalkar.
 *
 * Kurulum eski süreci öldürdüğü için uygulama kendini yeniden açamıyor
 * (Android arka plandan ekran açtırmıyor). Bunun yerine bildirim: kullanıcı
 * "Güncelle"ye bastıysa öne çıkar, dokununca uygulama açılır; otomatik
 * güncellemede sessizce bildirim çekmecesinde durur.
 */
class UpdatedReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        Tanilama.init(context)
        Lang.init(context)
        SelfUpdater.cleanupDownloads(context)

        // Bayrak yoksa güncelleme bizden gelmedi (adb, elle kurulum).
        val (version, interactive) = SelfUpdater.takeInstalled(context) ?: return
        val installed = SelfUpdater.installedVersion(context)
        Tanilama.olay(TAG, "Güncellendi: $installed (${if (interactive) "kullanıcı" else "otomatik"})")
        notify(context, installed ?: version, interactive)
    }

    private fun notify(context: Context, version: String, interactive: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return

        val channelId = if (interactive) CHANNEL_NOW else CHANNEL_QUIET
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = if (interactive) {
                // Kullanıcı az önce "Güncelle"ye bastı ve uygulama kapandı:
                // bildirim ekranın üstünde belirsin ki dokunup geri dönsün.
                NotificationChannel(CHANNEL_NOW, Lang.tr("Güncelleme tamamlandı", "Update finished"), NotificationManager.IMPORTANCE_HIGH)
            } else {
                NotificationChannel(CHANNEL_QUIET, Lang.tr("Otomatik güncellemeler", "Automatic updates"), NotificationManager.IMPORTANCE_LOW)
            }
            channel.setShowBadge(false)
            manager.createNotificationChannel(channel)
        }

        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(
                if (interactive) Notification.PRIORITY_HIGH else Notification.PRIORITY_LOW
            )
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(Lang.tr("oLusTifF güncellendi", "oLusTifF was updated"))
            .setContentText(Lang.tr("Sürüm $version kuruldu. Açmak için dokun.", "Version $version is installed. Tap to open."))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        manager.notify(NOTIFICATION_ID, notification)
    }

    companion object {
        /** Uygulama açılınca silinir (Android 17 uygulamayı zaten kendisi açıyor). */
        fun cancelNotification(context: Context) {
            context.getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
        }

        private const val TAG = "Guncelleme"
        private const val CHANNEL_NOW = "olustiff-update-done"
        private const val CHANNEL_QUIET = "olustiff-update-auto"
        private const val NOTIFICATION_ID = 4712
    }
}
