package com.olustiff.app.player

import android.app.PendingIntent
import android.content.Intent
import android.os.Bundle
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.CommandButton
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSession.MediaItemsWithStartPosition
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionError
import androidx.media3.session.SessionResult
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.olustiff.app.Lang
import com.olustiff.app.MainActivity
import com.olustiff.app.R
import com.olustiff.app.diag.Tanilama
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.guava.future
import kotlinx.coroutines.launch

/**
 * Uygulama arka plana alınsa ya da video ekranı kapatılsa bile oynatmayı
 * sürdüren medya oturumu — bildirimden ve kilit ekranından kontrol edilebilir.
 *
 * Player'ın kendisi [PlayerHolder]'da yaşıyor; bu servis onu yalnızca bir
 * MediaSession'a bağlar. Video yüzeyi ayrı olarak
 * [PlayerPlatformView] tarafından aynı player'a takılıp çıkarılır. Bu ayrım
 * sayesinde "ekranı kapat, müzik devam etsin" davranışı doğaldır ve akış asla
 * kendiliğinden video görünümüne geri dönmez.
 */
class PlaybackService : MediaLibraryService() {

    private var mediaSession: MediaLibrarySession? = null

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    private val trackListener = object : Player.Listener {
        override fun onMediaMetadataChanged(mediaMetadata: MediaMetadata) {
            refreshButtons()
        }
    }

    override fun onCreate() {
        super.onCreate()
        com.olustiff.app.Lang.init(this)

        val sessionActivityIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        // Sarmalayıcı, bildirim ve kilit ekranındaki ileri/geri düğmelerini
        // kendi kuyruğumuza bağlar (bkz. QueueAwarePlayer).
        //
        // MediaLibrarySession: Android Auto'nun araba ekranında gezilebilen
        // bir kitaplık (geçmiş, favoriler, listeler) ve arama istemesi için
        // (bkz. [CarLibrary]).
        val session = MediaLibrarySession.Builder(
            this,
            QueueAwarePlayer(this, PlayerHolder.getPlayer(this)),
            SessionCallback()
        )
            .setSessionActivity(sessionActivityIntent)
            // Bildirimde kapatma düğmesi: çalarken bildirim kaydırılarak
            // kapatılamıyor, kullanıcının oynatmayı bitirmek için uygulamayı
            // açması gerekiyordu.
            .setCustomLayout(buttons())
            .build()
        mediaSession = session

        // Kalp düğmesi çalan parçaya göre dolu/boş: parça değişince yenile.
        PlayerHolder.getPlayer(this).addListener(trackListener)

        // Oturumu servise kendimiz kaydediyoruz: aksi hâlde kayıt yalnızca bir
        // MediaController bağlandığında yapılır ve medya bildirimi hiç
        // oluşmaz. Bildirim olmadan Media3 startForeground çağıramaz, servis
        // de arka planda öldürülürdü.
        addSession(session)

        // Çalarken arabaya bağlanılırsa Android Auto bizi istiyor mu, izle.
        autoHintReceiver = AndroidAutoHint.register(this)
    }

    private var autoHintReceiver: android.content.BroadcastReceiver? = null

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? =
        mediaSession

    /**
     * Bildirim ve araba ekranındaki ek düğmeler: favori (kalp) ve kapat.
     *
     * Android Auto'da bunlar oynatma ekranında oynat/ileri/geri'nin yanında
     * çıkıyor: sürerken telefona uzanmadan şarkıyı favorilere eklemek için.
     */
    private fun buttons(): ImmutableList<CommandButton> = ImmutableList.of(favoriteButton(), closeButton())

    private fun refreshButtons() {
        mediaSession?.setCustomLayout(buttons())
    }

    private fun favoriteButton(): CommandButton {
        val current = PlaybackQueue.current()
        val on = current != null && CarLibrary.isFavorite(this, current.videoId)
        return CommandButton.Builder()
            .setDisplayName(
                if (on) Lang.tr("Favorilerden çıkar", "Remove from favorites")
                else Lang.tr("Favorilere ekle", "Add to favorites")
            )
            .setIconResId(if (on) R.drawable.ic_favorite else R.drawable.ic_favorite_border)
            .setSessionCommand(SessionCommand(ACTION_FAVORITE, Bundle.EMPTY))
            .setSlots(CommandButton.SLOT_BACK_SECONDARY, CommandButton.SLOT_OVERFLOW)
            .build()
    }

    private fun closeButton(): CommandButton = CommandButton.Builder()
        .setDisplayName(Lang.tr("Kapat", "Close"))
        .setIconResId(R.drawable.ic_notification_close)
        .setSessionCommand(SessionCommand(ACTION_CLOSE, Bundle.EMPTY))
        // Düğme sırasının SAĞ ucuna yerleşsin. Bildirimin sağ ÜST köşesi
        // (medya çıkışı seçicisinin olduğu yer) sistem arayüzüne ait;
        // uygulama oraya düğme koyamıyor. Yer bulunamazsa taşma menüsüne.
        .setSlots(
            CommandButton.SLOT_FORWARD_SECONDARY,
            CommandButton.SLOT_OVERFLOW
        )
        .build()

    /**
     * "Kapat" düğmesi ve araba kitaplığı.
     *
     * Kapat: düğmeyi kullanılabilir kılar ve basıldığında oynatmayı bitirir.
     * Kitaplık: Android Auto'nun gezdiği klasörler ve oradan seçilen parçanın
     * çalınması.
     */
    private inner class SessionCallback : MediaLibrarySession.Callback {

        override fun onGetLibraryRoot(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            params: LibraryParams?
        ): ListenableFuture<LibraryResult<MediaItem>> {
            // Android Auto bizi istedi: "Bilinmeyen kaynaklar" açık, yardım gereksiz.
            if (browser.packageName == AndroidAutoHint.GEARHEAD) {
                AndroidAutoHint.markSeen(this@PlaybackService)
            }
            return Futures.immediateFuture(LibraryResult.ofItem(CarLibrary.root(), params))
        }

        override fun onGetChildren(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            parentId: String,
            page: Int,
            pageSize: Int,
            params: LibraryParams?
        ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> {
            val all = CarLibrary.children(this@PlaybackService, parentId)
            val from = (page * pageSize).coerceAtMost(all.size)
            val to = (from + pageSize).coerceAtMost(all.size)
            return Futures.immediateFuture(
                LibraryResult.ofItemList(ImmutableList.copyOf(all.subList(from, to)), params)
            )
        }

        override fun onGetItem(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            mediaId: String
        ): ListenableFuture<LibraryResult<MediaItem>> {
            val item = CarLibrary.item(this@PlaybackService, mediaId)
            return Futures.immediateFuture(
                if (item != null) LibraryResult.ofItem(item, null)
                else LibraryResult.ofError(SessionError.ERROR_BAD_VALUE)
            )
        }

        override fun onSearch(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            query: String,
            params: LibraryParams?
        ): ListenableFuture<LibraryResult<Void>> = scope.future {
            val count = try {
                CarLibrary.search(query).size
            } catch (e: Exception) {
                Tanilama.olay(TAG, "Arabadan arama başarısız: $query", e)
                0
            }
            session.notifySearchResultChanged(browser, query, count, params)
            LibraryResult.ofVoid()
        }

        override fun onGetSearchResult(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            query: String,
            page: Int,
            pageSize: Int,
            params: LibraryParams?
        ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> {
            val all = CarLibrary.searchResults(query)
            val from = (page * pageSize).coerceAtMost(all.size)
            val to = (from + pageSize).coerceAtMost(all.size)
            return Futures.immediateFuture(
                LibraryResult.ofItemList(ImmutableList.copyOf(all.subList(from, to)), params)
            )
        }

        /**
         * Arabadan bir parça seçildi ya da sesli komutla "... çal" dendi.
         *
         * Kuyruk BİZİM kuyruğumuz: seçim [PlaybackQueue]'ya kuruluyor ve
         * oynatma her zamanki yoldan (çözümleme, adres tazeleme, ses kipi)
         * başlıyor. Oturuma dönen öğelerin adresi yok; [QueueAwarePlayer]
         * onları ExoPlayer'a geçirmeden yok sayıyor.
         */
        override fun onSetMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>,
            startIndex: Int,
            startPositionMs: Long
        ): ListenableFuture<MediaItemsWithStartPosition> = scope.future {
            playFromCar(mediaItems, startIndex)
            MediaItemsWithStartPosition(mediaItems, startIndex.coerceAtLeast(0), C.TIME_UNSET)
        }

        override fun onAddMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>
        ): ListenableFuture<MutableList<MediaItem>> = scope.future {
            playFromCar(mediaItems, 0)
            mediaItems
        }

        override fun onConnect(
            session: MediaSession,
            controller: MediaSession.ControllerInfo
        ): MediaSession.ConnectionResult {
            val commands = MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS
                .buildUpon()
                .add(SessionCommand(ACTION_CLOSE, Bundle.EMPTY))
                .add(SessionCommand(ACTION_FAVORITE, Bundle.EMPTY))
                .build()

            return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailableSessionCommands(commands)
                .build()
        }

        override fun onCustomCommand(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            customCommand: SessionCommand,
            args: Bundle
        ): ListenableFuture<SessionResult> {
            if (customCommand.customAction == ACTION_FAVORITE) {
                val current = PlaybackQueue.current()
                if (current != null) {
                    val added = CarLibrary.toggleFavorite(this@PlaybackService, current)
                    Tanilama.olay(TAG, "Favori ${if (added) "eklendi" else "çıkarıldı"}: ${current.videoId}")
                    refreshButtons()
                }
                return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
            }
            if (customCommand.customAction != ACTION_CLOSE) {
                return super.onCustomCommand(session, controller, customCommand, args)
            }

            // Kuyruğu da boşalt: yalnızca durdurmak bildirimi ayakta
            // bırakıyor, kullanıcı ise oynatmayı bitirmek istiyor.
            // Alttaki oynatıcı DOĞRUDAN durduruluyor: oturumun oynatıcısı
            // (QueueAwarePlayer) dışarıdan gelen "stop"u duraklatmaya
            // çeviriyor (araba teybi), "Kapat" ise gerçekten kapatmalı.
            val player = PlayerHolder.getPlayer(this@PlaybackService)
            player.stop()
            player.clearMediaItems()
            PlaybackQueue.clear()
            stopSelf()

            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }
    }

    private companion object {
        const val ACTION_CLOSE = "com.olustiff.app.CLOSE"
        const val ACTION_FAVORITE = "com.olustiff.app.FAVORITE"
        const val TAG = "PlaybackService"
    }

    /**
     * Kullanıcı uygulamayı görev listesinden kaydırdığında: oynatma duraklamışsa
     * servisi kapat, ama çalmaya devam ediyorsa (arka planda müzik senaryosu)
     * ayakta tut.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = PlayerHolder.getPlayer(this)
        if (!player.playWhenReady || player.mediaItemCount == 0) {
            stopSelf()
        }
    }

    /** Arabadan gelen seçimi kuyruğa kurup çalar. */
    private suspend fun playFromCar(mediaItems: List<MediaItem>, startIndex: Int) {
        val chosen = mediaItems.getOrNull(startIndex.coerceAtLeast(0)) ?: return
        val context = this
        val (queue, at) = try {
            val query = chosen.requestMetadata.searchQuery
            if (chosen.mediaId.isEmpty() && !query.isNullOrBlank()) {
                // "Hey Google, oLusTifF'te ... çal": ilk sonuç ve devamı.
                Tanilama.olay(TAG, "Arabadan sesli arama: $query")
                CarLibrary.search(query) to 0
            } else {
                CarLibrary.queueFor(context, chosen.mediaId, chosen) ?: return
            }
        } catch (e: Exception) {
            Tanilama.olay(TAG, "Arabadan seçilen açılamadı: ${chosen.mediaId}", e)
            return
        }
        if (queue.isEmpty()) return
        PlaybackQueue.set(queue, startIndex = -1)
        PlayerHolder.restoreSavedMode(context)
        PlayerHolder.userIntent()
        Tanilama.olay(TAG, "Arabadan çalınıyor: ${queue[at].videoId} (${queue.size} parçalık kuyruk)")
        scope.launch { PlayerHolder.playAt(context, at) }
    }

    override fun onDestroy() {
        scope.cancel()
        autoHintReceiver?.let { runCatching { unregisterReceiver(it) } }
        autoHintReceiver = null
        PlayerHolder.getPlayer(this).removeListener(trackListener)
        mediaSession?.release()
        mediaSession = null
        PlayerHolder.release()
        super.onDestroy()
    }
}
