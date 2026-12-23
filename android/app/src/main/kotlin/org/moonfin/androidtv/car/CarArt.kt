package org.moonfin.androidtv.car

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.LruCache
import androidx.car.app.model.CarIcon
import androidx.core.graphics.drawable.IconCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withContext
import org.moonfin.androidtv.R

/**
 * Turns the art URIs CarRemoteBridge sends (our own artwork provider, or a
 * bundled drawable) into car icons. Bitmaps load off the main thread; a
 * screen asks again once they're in.
 */
object CarArt {
    private val cache = object : LruCache<String, Bitmap>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }
    private val loading = mutableSetOf<String>()

    fun placeholder(context: Context, res: Int = R.drawable.ic_car_movie): CarIcon =
        CarIcon.Builder(IconCompat.createWithResource(context, res)).build()

    fun res(context: Context, res: Int): CarIcon = placeholder(context, res)

    /** The icon now if it's ready; else null, and [onReady] runs once it is. */
    fun icon(context: Context, scope: CoroutineScope, uri: String?, onReady: () -> Unit): CarIcon? {
        if (uri == null) return null
        if (uri.startsWith("android.resource://")) {
            val name = Uri.parse(uri).lastPathSegment ?: return null
            val id = context.resources.getIdentifier(name, "drawable", context.packageName)
            return if (id != 0) res(context, id) else null
        }
        return bitmap(context, scope, uri, onReady)?.let {
            CarIcon.Builder(IconCompat.createWithBitmap(it)).build()
        }
    }

    /**
     * Loads [uris] before a page shows, so its tiles don't open on
     * placeholders and then pop in. Gives up after [timeoutMs]; the rest
     * arrive as usual.
     */
    suspend fun preload(context: Context, uris: List<String?>, timeoutMs: Long = 2_500) {
        val wanted = uris.filterNotNull().distinct()
            .filter { !it.startsWith("android.resource://") && cache.get(it) == null }
        if (wanted.isEmpty()) return
        withTimeoutOrNull(timeoutMs) {
            coroutineScope {
                wanted.map { uri ->
                    async(Dispatchers.IO) {
                        decode(context, uri)?.let { cache.put(uri, it) }
                    }
                }.awaitAll()
            }
        }
    }

    private fun decode(context: Context, uri: String): Bitmap? = runCatching {
        context.contentResolver.openInputStream(Uri.parse(uri))?.use { BitmapFactory.decodeStream(it) }
    }.getOrNull()

    /** The decoded image now if it's ready; else null, and [onReady] runs once it is. */
    fun bitmap(context: Context, scope: CoroutineScope, uri: String, onReady: () -> Unit): Bitmap? {
        cache.get(uri)?.let { return it }
        synchronized(loading) { if (!loading.add(uri)) return null }
        scope.launch {
            val bitmap = withContext(Dispatchers.IO) { decode(context, uri) }
            synchronized(loading) { loading.remove(uri) }
            if (bitmap != null) {
                cache.put(uri, bitmap)
                onReady()
            }
        }
        return null
    }
}
