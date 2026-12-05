package com.olustiff.app.player

import android.content.Context
import com.olustiff.app.diag.Tanilama
import android.util.Log
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Medya oturumuna verilen player sarmalayıcısı.
 *
 * Neden gerekli: kuyruğumuz [PlaybackQueue]'da yaşıyor, ExoPlayer'ın kendi
 * oynatma listesi ise tek öğeli. Media3'ün bildirim sağlayıcısı ileri/geri
 * düğmelerini `COMMAND_SEEK_TO_NEXT/PREVIOUS` komutlarının varlığına bakarak
 * çiziyor; sarmalamadan bu komutlar "yok" göründüğü için bildirimde ve kilit
 * ekranında sonraki/önceki düğmeleri hiç çıkmıyordu.
 *
 * Burada komutları kuyruğun durumuna göre bildiriyor ve atlama isteklerini
 * kendi kuyruğumuza yönlendiriyoruz.
 */
class QueueAwarePlayer(
    private val context: Context,
    player: Player
) : ForwardingPlayer(player) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    /** Medya oturumunun dinleyicileri: tekrar/karıştırma değişince haber veriyoruz. */
    private val sessionListeners = CopyOnWriteArraySet<Player.Listener>()

    init {
        active = this
    }

    override fun addListener(listener: Player.Listener) {
        super.addListener(listener)
        sessionListeners += listener
    }

    override fun removeListener(listener: Player.Listener) {
        super.removeListener(listener)
        sessionListeners -= listener
    }

    // ## Tekrar ve karıştırma kuyruğumuzda yaşıyor, ExoPlayer'da DEĞİL
    //
    // Araba teybi (AVRCP), kilit ekranı ve sistem medya kontrolleri tekrar
    // modunu medya oturumu üzerinden `setRepeatMode` ile gönderiyor.
    // Sarmalanmadan bu doğrudan ExoPlayer'a gidiyordu: ExoPlayer'ın listesi
    // tek öğeli olduğu için REPEAT_MODE_ONE/ALL aynı parçayı SONSUZA DEK
    // döndürüyor, parça hiç "bitmediği" için kuyruk ilerlemiyordu. Uygulamada
    // tekrar "kapalı" görünüyor, ayar değiştirmek de işe yaramıyordu
    // (5 Ara 2026: 6 dakikalık parça 35 dakika aralıksız çaldı).
    // ExoPlayer hep REPEAT_MODE_OFF kalıyor; istek kuyruğa yönlendiriliyor.

    override fun getRepeatMode(): Int = when (PlaybackQueue.repeatMode) {
        PlaybackQueue.RepeatMode.ONE -> Player.REPEAT_MODE_ONE
        PlaybackQueue.RepeatMode.ALL -> Player.REPEAT_MODE_ALL
        PlaybackQueue.RepeatMode.OFF -> Player.REPEAT_MODE_OFF
    }

    override fun setRepeatMode(repeatMode: Int) {
        PlaybackQueue.setRepeatMode(
            when (repeatMode) {
                Player.REPEAT_MODE_ONE -> PlaybackQueue.RepeatMode.ONE
                Player.REPEAT_MODE_ALL -> PlaybackQueue.RepeatMode.ALL
                else -> PlaybackQueue.RepeatMode.OFF
            }
        )
        Tanilama.olay("OlustiffQueuePlayer", "Dışarıdan tekrar modu: ${PlaybackQueue.repeatMode}")
        PlayerHolder.onQueueAdvanced?.invoke()
        notifySettingsChanged()
    }

    // ## Arabadan seçilen öğeler ExoPlayer'a GİTMİYOR
    //
    // Android Auto bir parça seçince oturum önce PlaybackService'teki
    // onSetMediaItems ile oynatmayı bizim kuyruğumuza kuruyor, ardından aynı
    // öğeleri buraya `setMediaItems` ile veriyor. O öğelerin adresi yok
    // (yalnızca kimlik ve başlık); ExoPlayer'a geçseler çalanın yerine
    // açılamayan boş bir öğe koyarlardı. Adressiz öğeler yok sayılıyor.

    private fun List<MediaItem>.areBrowseItems() =
        isNotEmpty() && all { it.localConfiguration == null }

    override fun setMediaItems(mediaItems: MutableList<MediaItem>, resetPosition: Boolean) {
        if (mediaItems.areBrowseItems()) return
        super.setMediaItems(mediaItems, resetPosition)
    }

    override fun setMediaItems(mediaItems: MutableList<MediaItem>, startIndex: Int, startPositionMs: Long) {
        if (mediaItems.areBrowseItems()) return
        super.setMediaItems(mediaItems, startIndex, startPositionMs)
    }

    override fun addMediaItems(mediaItems: MutableList<MediaItem>) {
        if (mediaItems.areBrowseItems()) return
        super.addMediaItems(mediaItems)
    }

    override fun addMediaItems(index: Int, mediaItems: MutableList<MediaItem>) {
        if (mediaItems.areBrowseItems()) return
        super.addMediaItems(index, mediaItems)
    }

    override fun getShuffleModeEnabled(): Boolean = PlaybackQueue.shuffle

    override fun setShuffleModeEnabled(shuffleModeEnabled: Boolean) {
        PlaybackQueue.setShuffle(shuffleModeEnabled)
        Tanilama.olay("OlustiffQueuePlayer", "Dışarıdan karıştırma: $shuffleModeEnabled")
        PlayerHolder.onQueueAdvanced?.invoke()
        notifySettingsChanged()
    }

    /** Oturuma (bildirim, araba) güncel tekrar/karıştırma durumunu bildirir. */
    private fun notifySettingsChanged() {
        val repeat = repeatMode
        val shuffle = shuffleModeEnabled
        for (listener in sessionListeners) {
            listener.onRepeatModeChanged(repeat)
            listener.onShuffleModeEnabledChanged(shuffle)
        }
    }

    companion object {
        @Volatile
        private var active: QueueAwarePlayer? = null

        /** Ayar uygulamanın içinden değişti: oturum da görsün. Ana iş parçacığından çağrılmalı. */
        fun settingsChangedInApp() {
            active?.notifySettingsChanged()
        }
    }

    override fun getAvailableCommands(): Player.Commands {
        return super.getAvailableCommands().buildUpon()
            .addIf(Player.COMMAND_SEEK_TO_NEXT, PlaybackQueue.hasNext())
            .addIf(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, PlaybackQueue.hasNext())
            .addIf(Player.COMMAND_SEEK_TO_PREVIOUS, PlaybackQueue.hasPrevious())
            .addIf(
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                PlaybackQueue.hasPrevious()
            )
            .build()
    }

    override fun isCommandAvailable(command: Int): Boolean =
        availableCommands.contains(command)

    override fun hasNextMediaItem(): Boolean = PlaybackQueue.hasNext()

    override fun hasPreviousMediaItem(): Boolean = PlaybackQueue.hasPrevious()

    override fun seekToNext() = goNext()

    override fun seekToNextMediaItem() = goNext()

    override fun seekToPrevious() = goPrevious()

    override fun seekToPreviousMediaItem() = goPrevious()

    // Bildirim, kilit ekranı, araba teybi ve direksiyon tuşları buradan
    // geliyor: hepsi kullanıcının iradesi, çıkış kilidini kaldırır.
    override fun play() {
        PlayerHolder.userIntent()
        super.play()
    }

    override fun setPlayWhenReady(playWhenReady: Boolean) {
        if (playWhenReady) PlayerHolder.userIntent()
        super.setPlayWhenReady(playWhenReady)
    }

    /**
     * Dışarıdan gelen "durdur" DURAKLATMA olarak uygulanıyor.
     *
     * Araba teybi (cihazda: Pioneer MVH-AV280BT) kontak kapanırken ya da
     * kaynak değişirken önce STOP gönderip sonra Bluetooth'u kesiyor.
     * Gerçek durdurma oynatıcıyı boşaltıyordu: şarkı ve konum kayboluyor,
     * araba yeniden bağlanınca "sürdürülecek bir şey yok" denip kayıtlı
     * parça BAŞTAN açılıyordu. Duraklatınca araba bağlanınca kaldığı yerden
     * sürüyor — diğer müzik uygulamaları da böyle davranıyor.
     */
    override fun stop() {
        super.setPlayWhenReady(false)
    }

    private fun goNext() {
        PlayerHolder.userIntent()
        scope.launch { guarded { PlayerHolder.playNext(context) } }
    }

    /**
     * Oynatma adımını çalıştırır, istisnayı yutmadan günlüğe yazar.
     *
     * Buradaki koruma özellikle önemli: arabanın direksiyon ve teyp
     * tuşlarından gelen "sonraki/önceki" komutları bu yoldan geçiyor.
     * Korumasızken ağ sektiğinde yakalanmayan istisna süreci öldürüyordu —
     * kullanıcı bunu "tuşa bastım, müzik komple durdu" diye görüyor.
     */
    private suspend fun guarded(step: suspend () -> Unit) {
        try {
            step()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Tanilama.olay("OlustiffQueuePlayer", "Kuyruk komutu başarısız", e)
        }
    }

    /**
     * Parçanın başına sarma yerine gerçekten önceki parçaya geçer; kuyruğun
     * başındaysak başa sarmak daha doğal olduğu için o davranışa düşeriz.
     */
    private fun goPrevious() {
        PlayerHolder.userIntent()
        if (!PlaybackQueue.hasPrevious()) {
            seekTo(0)
            return
        }
        scope.launch { guarded { PlayerHolder.playPrevious(context) } }
    }
}
