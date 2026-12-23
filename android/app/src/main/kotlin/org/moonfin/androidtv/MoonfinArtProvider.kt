package org.moonfin.androidtv

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.os.ParcelFileDescriptor
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * Serves browse artwork to the Android Auto host as content:// URIs.
 *
 * The car host fetches browse icons in its own process, which refuses cleartext
 * http and has no server credentials, so a raw home-server image URL never
 * loads. The Dart browse layer instead hands out content://<app>.artwork/img?u=<url>
 * URIs pointing here; on first read we download the image in the app's own
 * process (cleartext and auth allowed), cache it, and return the file.
 *
 * The provider is exported because audio_service's MediaBrowserService hands the
 * icon URI to the car process without granting it any read permission, so an
 * unexported provider is unreadable there. To keep an exported provider from
 * being an open image proxy, we only fetch http/https URLs whose host is one of
 * the signed-in servers the Dart layer recorded in moonfin_art_hosts.
 */
class MoonfinArtProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (uri.path == "/letter") return letterTile(uri.getQueryParameter("c"))
        if (uri.path == "/tile") return titleTile(uri)
        val remote = uri.getQueryParameter("u")
            ?: throw FileNotFoundException("missing url")
        val url = try {
            URL(remote)
        } catch (e: Exception) {
            throw FileNotFoundException("bad url")
        }
        if (url.protocol != "http" && url.protocol != "https") {
            throw FileNotFoundException("unsupported scheme")
        }
        if (url.host !in allowedHosts()) {
            throw FileNotFoundException("host not allowed")
        }
        val ctx = context ?: throw FileNotFoundException("no context")
        val dir = File(ctx.cacheDir, "carart").apply { mkdirs() }
        val file = File(dir, hashName(remote))
        if (!file.exists() || file.length() == 0L) {
            download(withToken(url), file)
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    // The browse-by-letter tiles. The car tints category icons, so this is a
    // white glyph on a clear background, drawn once and cached. Only '#' and
    // A-Z are drawn, so nothing else from the URI reaches the canvas.
    private fun letterTile(raw: String?): ParcelFileDescriptor {
        val letter = raw?.takeIf { it == "#" || (it.length == 1 && it[0] in 'A'..'Z') }
            ?: throw FileNotFoundException("bad letter")
        val ctx = context ?: throw FileNotFoundException("no context")
        val dir = File(ctx.cacheDir, "carart").apply { mkdirs() }
        val file = File(dir, "letter_${letter[0].code}.png")
        if (!file.exists() || file.length() == 0L) {
            val size = 192
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                textAlign = Paint.Align.CENTER
                textSize = size * 0.6f
                typeface = Typeface.DEFAULT_BOLD
            }
            val baseline = size / 2f - (paint.descent() + paint.ascent()) / 2f
            Canvas(bitmap).drawText(letter, size / 2f, baseline, paint)
            val tmp = File.createTempFile("letter", ".tmp", dir)
            try {
                tmp.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                if (!tmp.renameTo(file)) tmp.copyTo(file, overwrite = true)
            } finally {
                bitmap.recycle()
                if (tmp.exists()) tmp.delete()
            }
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    /**
     * An Apple TV-style tile for the car's video shelves, drawn once and
     * cached: the backdrop (b) filling the square under a soft dark fade,
     * with the title's logo (l) or its name (t) across the bottom. With no
     * backdrop the poster (p) is used as it is, and with no art at all the
     * name sits on a dark gradient, so no tile is ever a flat placeholder.
     */
    private fun titleTile(uri: Uri): ParcelFileDescriptor {
        val ctx = context ?: throw FileNotFoundException("no context")
        val dir = File(ctx.cacheDir, "carart").apply { mkdirs() }
        val file = File(dir, "tile_" + hashName(uri.toString()) + ".jpg")
        if (file.exists() && file.length() > 0L) {
            return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        }
        val title = (uri.getQueryParameter("t") ?: "").take(80)
        val backdrop = uri.getQueryParameter("b")?.let { fetchBitmap(it, dir, 900) }
        val poster = if (backdrop == null) {
            uri.getQueryParameter("p")?.let { fetchBitmap(it, dir, 600) }
        } else {
            null
        }
        val logo = if (backdrop != null) {
            uri.getQueryParameter("l")?.let { fetchBitmap(it, dir, 600) }
        } else {
            null
        }

        val size = 600
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val art = backdrop ?: poster
        if (art != null) {
            drawCover(canvas, art, size, paint)
        } else {
            paint.shader = LinearGradient(
                0f, 0f, size.toFloat(), size.toFloat(),
                Color.rgb(0x1c, 0x1f, 0x2e), Color.rgb(0x3a, 0x22, 0x4a),
                Shader.TileMode.CLAMP,
            )
            canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), paint)
            paint.shader = null
        }
        if (backdrop != null) {
            // The fade keeps the logo or name readable on any backdrop.
            paint.shader = LinearGradient(
                0f, size * 0.42f, 0f, size.toFloat(),
                Color.TRANSPARENT, Color.argb(215, 0, 0, 0),
                Shader.TileMode.CLAMP,
            )
            canvas.drawRect(0f, size * 0.42f, size.toFloat(), size.toFloat(), paint)
            paint.shader = null
            if (logo != null) {
                val box = RectF(size * 0.1f, size * 0.62f, size * 0.9f, size * 0.92f)
                val scale = minOf(box.width() / logo.width, box.height() / logo.height)
                val w = logo.width * scale
                val h = logo.height * scale
                val left = box.centerX() - w / 2
                val top = box.bottom - h
                canvas.drawBitmap(logo, null, RectF(left, top, left + w, top + h), paint)
            } else {
                drawTitle(canvas, title, size, bottomAligned = true)
            }
        } else if (poster == null) {
            drawTitle(canvas, title, size, bottomAligned = false)
        }
        listOfNotNull(backdrop, poster, logo).forEach { it.recycle() }

        val tmp = File.createTempFile("tile", ".tmp", dir)
        try {
            tmp.outputStream().use { out.compress(Bitmap.CompressFormat.JPEG, 90, it) }
            if (!tmp.renameTo(file)) tmp.copyTo(file, overwrite = true)
        } finally {
            out.recycle()
            if (tmp.exists()) tmp.delete()
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    /** Fills the square with [art], cropped from its centre. */
    private fun drawCover(canvas: Canvas, art: Bitmap, size: Int, paint: Paint) {
        val side = minOf(art.width, art.height)
        val src = Rect(
            (art.width - side) / 2,
            (art.height - side) / 2,
            (art.width + side) / 2,
            (art.height + side) / 2,
        )
        canvas.drawBitmap(art, src, Rect(0, 0, size, size), paint)
    }

    /** The name in bold white, wrapped to at most three lines. */
    private fun drawTitle(canvas: Canvas, title: String, size: Int, bottomAligned: Boolean) {
        if (title.isBlank()) return
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            textSize = size * 0.095f
            setShadowLayer(8f, 0f, 2f, Color.argb(160, 0, 0, 0))
        }
        val maxWidth = size * 0.84f
        val lines = mutableListOf<String>()
        var line = ""
        for (word in title.split(' ')) {
            val next = if (line.isEmpty()) word else "$line $word"
            if (paint.measureText(next) <= maxWidth || line.isEmpty()) {
                line = next
            } else {
                lines += line
                line = word
            }
        }
        if (line.isNotEmpty()) lines += line
        val shown = lines.take(3).toMutableList()
        if (lines.size > 3) shown[2] = shown[2].trimEnd() + "…"
        val lineHeight = paint.textSize * 1.15f
        val block = lineHeight * shown.size
        var y = if (bottomAligned) size * 0.9f - block + paint.textSize else (size - block) / 2f + paint.textSize
        for (text in shown) {
            val ellipsized = if (paint.measureText(text) > maxWidth) {
                var t = text
                while (t.length > 1 && paint.measureText("$t…") > maxWidth) t = t.dropLast(1)
                "$t…"
            } else {
                text
            }
            canvas.drawText(ellipsized, size * 0.08f, y, paint)
            y += lineHeight
        }
    }

    /** Downloads [remote] (an allowed server image) and decodes it, about [maxSide] px. */
    private fun fetchBitmap(remote: String, dir: File, maxSide: Int): Bitmap? = try {
        val url = URL(remote)
        if ((url.protocol != "http" && url.protocol != "https") || url.host !in allowedHosts()) {
            null
        } else {
            val file = File(dir, hashName(remote))
            if (!file.exists() || file.length() == 0L) download(withToken(url), file)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.path, bounds)
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSide) sample *= 2
            BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
        }
    } catch (_: Exception) {
        null
    }

    // shared_preferences stores its keys under the flutter. prefix.
    private fun flutterPref(key: String): String? = context
        ?.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        ?.getString("flutter.$key", null)

    private fun allowedHosts(): Set<String> {
        val raw = flutterPref("moonfin_art_hosts") ?: ""
        return raw.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toSet()
    }

    // The app keeps the server token out of the URI, so it's added back here.
    // URIs saved by older builds still carry it and are left as they are.
    private fun withToken(url: URL): URL {
        val raw = flutterPref("moonfin_art_tokens") ?: return url
        val port = if (url.port == -1) url.defaultPort else url.port
        val token = runCatching {
            JSONObject(raw).optString("${url.protocol}://${url.host.lowercase()}:$port")
        }.getOrNull()
        if (token.isNullOrEmpty()) return url
        val name = token.substringBefore('=')
        val query = url.query
        if (query != null &&
            query.split('&').any { it.substringBefore('=').equals(name, ignoreCase = true) }
        ) {
            return url
        }
        return URL("$url${if (query == null) "?" else "&"}$token")
    }

    private fun download(url: URL, dest: File) {
        val tmp = File.createTempFile("art", ".tmp", dest.parentFile)
        var conn: HttpURLConnection? = null
        try {
            conn = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = 8000
                readTimeout = 8000
                instanceFollowRedirects = true
            }
            // Self-signed trust and client certificates come from the process
            // defaults that moonfin_native_video's TlsPolicy sets.
            if (conn.responseCode !in 200..299) {
                throw FileNotFoundException("http ${conn.responseCode}")
            }
            val contentType = conn.contentType
            conn.inputStream.use { input ->
                tmp.outputStream().use { output -> input.copyTo(output) }
            }
            // Reject non-images (e.g. an HTML login page returned by an auth
            // proxy) so a bogus body is never cached as a permanent broken tile.
            if (!looksLikeImage(contentType, tmp)) {
                throw FileNotFoundException("not an image")
            }
            // A concurrent read may have already produced the file; keep the
            // first result and drop ours.
            if (!dest.exists() && !tmp.renameTo(dest)) {
                tmp.copyTo(dest, overwrite = true)
            }
        } catch (e: Exception) {
            throw FileNotFoundException(e.message)
        } finally {
            conn?.disconnect()
            if (tmp.exists()) tmp.delete()
        }
    }

    // An image never begins with '<'; a login/error page (HTML/XML) does. Trust
    // an explicit image/* content-type, reject an explicit textual one, and
    // otherwise sniff the leading bytes.
    private fun looksLikeImage(contentType: String?, file: File): Boolean {
        val ct = contentType?.substringBefore(';')?.trim()?.lowercase()
        if (ct != null && ct.startsWith("image/")) return true
        if (ct != null && (ct.startsWith("text/") || ct.contains("html") || ct.contains("json"))) {
            return false
        }
        return try {
            val head = ByteArray(8)
            val n = file.inputStream().use { it.read(head) }
            if (n <= 0) false else String(head, 0, n).trimStart().firstOrNull() != '<'
        } catch (_: Exception) {
            false
        }
    }

    private fun hashName(value: String): String {
        val digest = MessageDigest.getInstance("SHA-1").digest(value.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }

    override fun getType(uri: Uri): String = "image/*"

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(
        uri: Uri,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0
}
