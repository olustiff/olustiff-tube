package com.olustiff.app.player

import android.content.Context
import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import com.olustiff.app.Lang
import com.olustiff.app.extractor.ExtractionService
import org.json.JSONArray
import org.json.JSONObject

/**
 * Android Auto (ve diğer medya tarayıcıları) için kitaplık ağacı.
 *
 * Araba ekranında gezilen klasörler:
 *
 * ```
 * kök
 * ├── Sıradakiler      (çalan kuyruk)
 * ├── Geçmiş
 * ├── Favoriler
 * └── Çalma listeleri
 *     └── <her liste>
 * ```
 *
 * Veriler Dart tarafının `LibraryStore`'unun yazdığı tercih dosyasından
 * OKUNUYOR: araba bağlandığında uygulamanın arayüzü hiç açılmamış olabilir,
 * Dart motoru çalışmıyor olabilir.
 *
 * ## Kimlikler
 *
 * Klasör: `history`, `favorites`, `playlists`, `playlist:<ad>`, `queue`.
 * Parça: `<klasör>|<videoId>`. Parçaya dokunulunca o klasörün TAMAMI kuyruk
 * oluyor ve dokunulan parçadan başlıyor — bir listeden şarkı seçen kişi
 * listenin devamını da dinlemek istiyor.
 */
object CarLibrary {
    const val ROOT = "root"
    private const val QUEUE = "queue"
    private const val HISTORY = "history"
    private const val FAVORITES = "favorites"
    private const val PLAYLISTS = "playlists"
    private const val PLAYLIST_PREFIX = "playlist:"
    const val SEARCH_PREFIX = "search:"
    private const val SEP = "|"

    /** Arabada uzun listeler gezilmiyor; ilk bu kadarı yeter. */
    private const val LIST_LIMIT = 100

    /** Son aramanın sonuçları: parçaya dokunulunca kuyruk bunlardan kuruluyor. */
    @Volatile
    private var lastSearch: Pair<String, List<PlaybackQueue.Item>>? = null

    fun root(): MediaItem = folder(ROOT, "oLusTifF")

    fun children(context: Context, parentId: String): List<MediaItem> = when (parentId) {
        ROOT -> listOf(
            folder(QUEUE, Lang.tr("Sıradakiler", "Up next")),
            folder(HISTORY, Lang.tr("Geçmiş", "History")),
            folder(FAVORITES, Lang.tr("Favoriler", "Favorites")),
            folder(PLAYLISTS, Lang.tr("Çalma listeleri", "Playlists")),
        )
        PLAYLISTS -> playlistNames(context).map { folder(PLAYLIST_PREFIX + it, it) }
        else -> tracks(context, parentId).map { track(parentId, it) }
    }

    fun item(context: Context, mediaId: String): MediaItem? {
        if (mediaId == ROOT) return root()
        val (parent, videoId) = split(mediaId) ?: return null
        return tracks(context, parent).firstOrNull { it.videoId == videoId }?.let { track(parent, it) }
    }

    /**
     * Dokunulan parça için kuyruk ve başlangıç konumu.
     *
     * Bulunamazsa (liste arada değişmiş olabilir) yalnızca o parça çalınıyor.
     */
    fun queueFor(context: Context, mediaId: String, fallback: MediaItem): Pair<List<PlaybackQueue.Item>, Int>? {
        val split = split(mediaId)
        if (split != null) {
            val (parent, videoId) = split
            val list = tracks(context, parent)
            val at = list.indexOfFirst { it.videoId == videoId }
            if (at >= 0) return list to at
            val meta = fallback.mediaMetadata
            return listOf(
                PlaybackQueue.Item(
                    videoId = videoId,
                    title = meta.title?.toString() ?: "",
                    uploaderName = meta.artist?.toString(),
                    thumbnailUrl = meta.artworkUri?.toString()
                )
            ) to 0
        }
        return null
    }

    /** Sesli ya da yazılı arama: sonuçları kuyruk yapılabilecek biçimde döner. */
    suspend fun search(query: String): List<PlaybackQueue.Item> {
        @Suppress("UNCHECKED_CAST")
        val items = ExtractionService.search(query, keepSession = false)["items"]
            as? List<Map<String, Any?>> ?: emptyList()
        val result = items.mapNotNull { m ->
            val id = m["videoId"] as? String ?: return@mapNotNull null
            PlaybackQueue.Item(
                videoId = id,
                title = m["title"] as? String ?: "",
                uploaderName = m["uploaderName"] as? String,
                thumbnailUrl = m["thumbnailUrl"] as? String
            )
        }
        lastSearch = query to result
        return result
    }

    fun searchResults(query: String): List<MediaItem> {
        val (q, items) = lastSearch ?: return emptyList()
        if (q != query) return emptyList()
        return items.map { track(SEARCH_PREFIX + query, it) }
    }

    // --- Okuma ---

    private fun tracks(context: Context, parentId: String): List<PlaybackQueue.Item> = when {
        parentId == QUEUE -> PlaybackQueue.snapshot()
        parentId == HISTORY -> decode(prefs(context).getString("flutter.watch_history", null))
        parentId == FAVORITES -> decode(prefs(context).getString("flutter.favorites", null))
        parentId.startsWith(PLAYLIST_PREFIX) -> {
            val name = parentId.removePrefix(PLAYLIST_PREFIX)
            playlists(context)?.optJSONArray(name)?.let { decode(it) } ?: emptyList()
        }
        parentId.startsWith(SEARCH_PREFIX) -> {
            val (q, items) = lastSearch ?: return emptyList()
            if (q == parentId.removePrefix(SEARCH_PREFIX)) items else emptyList()
        }
        else -> emptyList()
    }.take(LIST_LIMIT)

    private fun playlistNames(context: Context): List<String> =
        playlists(context)?.keys()?.asSequence()?.toList() ?: emptyList()

    private fun playlists(context: Context): JSONObject? = try {
        prefs(context).getString("flutter.playlists", null)?.let { JSONObject(it) }
    } catch (e: Exception) {
        null
    }

    private fun decode(raw: String?): List<PlaybackQueue.Item> = try {
        if (raw == null) emptyList() else decode(JSONArray(raw))
    } catch (e: Exception) {
        emptyList()
    }

    private fun decode(array: JSONArray): List<PlaybackQueue.Item> =
        (0 until array.length()).mapNotNull { i ->
            val o = array.optJSONObject(i) ?: return@mapNotNull null
            val id = o.optString("videoId").takeIf { it.isNotEmpty() && it != "null" }
                ?: return@mapNotNull null
            PlaybackQueue.Item(
                videoId = id,
                title = o.optString("title"),
                uploaderName = o.optString("uploaderName").takeIf { it.isNotEmpty() && it != "null" },
                thumbnailUrl = o.optString("thumbnailUrl").takeIf { it.isNotEmpty() && it != "null" }
            )
        }

    private fun prefs(context: Context) =
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

    // --- MediaItem kurma ---

    private fun split(mediaId: String): Pair<String, String>? {
        val at = mediaId.lastIndexOf(SEP)
        if (at <= 0 || at == mediaId.length - 1) return null
        return mediaId.substring(0, at) to mediaId.substring(at + 1)
    }

    private fun folder(id: String, title: String): MediaItem = MediaItem.Builder()
        .setMediaId(id)
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(title)
                .setIsBrowsable(true)
                .setIsPlayable(false)
                .setMediaType(MediaMetadata.MEDIA_TYPE_FOLDER_MIXED)
                .build()
        )
        .build()

    private fun track(parentId: String, item: PlaybackQueue.Item): MediaItem = MediaItem.Builder()
        .setMediaId(parentId + SEP + item.videoId)
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(item.title)
                .setArtist(item.uploaderName)
                .setArtworkUri(item.thumbnailUrl?.let(Uri::parse))
                .setIsBrowsable(false)
                .setIsPlayable(true)
                .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
                .build()
        )
        .build()
}
