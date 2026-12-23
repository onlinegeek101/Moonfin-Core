package org.moonfin.androidtv.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.os.SystemClock
import android.text.format.DateFormat
import androidx.car.app.CarContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import org.moonfin.androidtv.R
import org.moonfin.androidtv.car.RoxyPaint.Companion.BURGUNDY_DEEP
import org.moonfin.androidtv.car.RoxyPaint.Companion.BURGUNDY_LIGHT
import org.moonfin.androidtv.car.RoxyPaint.Companion.CREAM
import org.moonfin.androidtv.car.RoxyPaint.Companion.GLASS
import org.moonfin.androidtv.car.RoxyPaint.Companion.GOLD
import org.moonfin.androidtv.car.RoxyPaint.Companion.GREEN
import org.moonfin.androidtv.car.RoxyPaint.Companion.INK
import org.moonfin.androidtv.car.RoxyPaint.Companion.SOFT
import org.moonfin.androidtv.car.RoxyPaint.Companion.alpha
import java.util.Date

/**
 * The "Roxy TV" car app's screens, drawn on the car's surface to match the
 * design mockups: Watch (hero + Up Next), Library, Search, Now Playing (the
 * remote), a title page, and pages behind tiles. Taps arrive as points and
 * hit the boxes recorded while drawing.
 */
class RoxyUi(
    private val context: CarContext,
    private val bridge: CarBridge,
    private val scope: CoroutineScope,
    private val redraw: () -> Unit,
    private val askForSearch: () -> Unit,
) {
    enum class Tab { WATCH, LIBRARY, MUSIC, SEARCH, NOW }

    sealed interface Page {
        data class Detail(val tile: CarTile) : Page
        data class Shelf(val tile: CarTile) : Page
        data class Local(val title: String, val shelves: List<CarShelf>) : Page
        data class Music(val tile: CarTile) : Page
    }

    private class Hit(val r: RectF, val row: String?, val tap: () -> Unit)

    private val p = RoxyPaint(context)
    private val hits = mutableListOf<Hit>()
    private val rowScroll = mutableMapOf<String, Float>()
    private val rowMax = mutableMapOf<String, Float>()
    private var lastRow: String? = null
    private var firstRow: String? = null
    private var pageScroll = 0f
    private var pageScrollMax = 0f
    private var scale = 1f
    private var originX = 0f
    private var originY = 0f

    var tab = Tab.WATCH
        private set
    private val stack = mutableListOf<Page>()

    private var player: String? = null
    private var home: List<CarShelf>? = null
    private var selected: CarTile? = null
    private val details = mutableMapOf<String, Map<String, Any?>>()
    private val pages = mutableMapOf<String, List<CarShelf>>()
    private var library: CarShelf? = null
    private var query = ""
    private var results: List<CarTile>? = null
    private var searching = false
    private var now: Map<String, Any?>? = null
    private var nowAt = 0L
    private var holdPlayingUntil = 0L
    /** When the server last said something was playing. */
    private var seenPlayingAt = 0L
    private var holdStoppedUntil = 0L
    private var music: List<CarShelf>? = null
    private val musicPages = mutableMapOf<String, List<CarShelf>>()
    /** Music playing here, on the phone and the car's speakers. */
    private var song: Map<String, Any?>? = null
    private var songAt = 0L
    private var sending: String? = null
    private var toast: String? = null
    private var toastUntil = 0L

    private val playerName get() = player ?: bridge.playerName ?: ""

    /** Whether Now Playing is on screen, which the host polls for. */
    val showsRemote get() = tab == Tab.NOW && stack.isEmpty()

    /** Whether the clock on Now Playing is running, which the host ticks for. */
    val clockRunning get() = showsRemote && (
        (now?.get("playing") == true && now?.get("paused") != true) ||
            (showsSong && song?.get("paused") != true)
        )

    /** Now Playing shows the music when nothing plays on the car player. */
    private val showsSong get() = song?.get("playing") == true && now?.get("playing") != true

    // ---------------------------------------------------------------- data

    fun load() {
        scope.launch {
            val page = bridge.map("home")
            val shelves = parseShelves(page)
            player = page?.get("player") as? String ?: player
            CarArt.preload(context, shelves.flatMap { s -> s.tiles.take(6).flatMap { listOf(it.backdrop ?: it.art, it.logo) } })
            home = shelves
            if (selected == null || shelves.none { s -> s.tiles.any { it.id == selected?.id } }) {
                selected = rows().firstOrNull()?.tiles?.firstOrNull()
            }
            redraw()
        }
    }

    /** The Watch rows: every shelf but the library tiles. */
    private fun rows(): List<CarShelf> = home.orEmpty()
        .map { s -> CarShelf(s.title, s.tiles.filter { !it.isCategory && !it.id.startsWith("msg|") }) }
        .filter { it.tiles.isNotEmpty() }

    private fun loadPage(tile: CarTile) {
        if (pages.containsKey(tile.id)) return
        scope.launch {
            val shelves = parseShelves(bridge.map("children", mapOf("id" to tile.id)))
            CarArt.preload(context, shelves.flatMap { s -> s.tiles.take(6).map { it.backdrop ?: it.poster ?: it.art } })
            pages[tile.id] = shelves
            redraw()
        }
    }

    private fun loadDetail(tile: CarTile) {
        if (details.containsKey(tile.id)) return
        scope.launch {
            val info = bridge.map("detail", mapOf("id" to tile.id)) ?: return@launch
            CarArt.preload(context, listOf(info["hero"] as? String, info["logo"] as? String), 1_500)
            details[tile.id] = info
            redraw()
        }
    }

    private fun loadLibrary() {
        if (library != null) return
        val movies = home.orEmpty().flatMap { it.tiles }.firstOrNull { it.isCategory && it.id.endsWith("|movies") } ?: return
        scope.launch {
            val shelves = parseShelves(bridge.map("children", mapOf("id" to movies.id)))
            library = shelves.firstOrNull { s -> s.tiles.any { !it.isLetter } }
            CarArt.preload(context, library?.tiles?.take(8)?.map { it.poster ?: it.art }.orEmpty())
            redraw()
        }
    }

    fun search(text: String) {
        query = text
        if (text.isBlank()) return
        searching = true
        tab = Tab.SEARCH
        stack.clear()
        redraw()
        scope.launch {
            val found = parseShelves(bridge.map("search", mapOf("query" to text))).flatMap { it.tiles }
            if (text != query) return@launch
            CarArt.preload(context, found.take(4).flatMap { listOf(it.backdrop, it.poster ?: it.art, it.logo) })
            results = found
            searching = false
            redraw()
        }
    }

    fun poll() {
        scope.launch {
            bridge.map("musicNow")?.let {
                song = it
                songAt = SystemClock.elapsedRealtime()
                (it["art"] as? String)?.let { art -> CarArt.preload(context, listOf(art), 1_500) }
                redraw()
            }
        }
        scope.launch {
            val fresh = bridge.map("nowPlaying") ?: return@launch
            val clock = SystemClock.elapsedRealtime()
            val playing = fresh["playing"] == true
            if (!playing && clock < holdPlayingUntil) return@launch
            // A player retrying a stream drops off the server for a few
            // seconds at a time; don't flash "Nothing is playing" for that.
            if (!playing && now?.get("playing") == true && clock - seenPlayingAt < GAP_MS) return@launch
            if (playing) seenPlayingAt = clock
            if (playing && clock < holdStoppedUntil) return@launch
            if (playing) holdPlayingUntil = 0L
            (fresh["hero"] as? String)?.let { CarArt.preload(context, listOf(it, fresh["logo"] as? String), 1_500) }
            now = fresh
            nowAt = clock
            player = fresh["player"] as? String ?: player
            redraw()
        }
    }

    private fun loadMusic() {
        if (music != null) return
        scope.launch {
            val shelves = parseShelves(bridge.map("music"))
            CarArt.preload(context, shelves.flatMap { s -> s.tiles.take(6).map { it.art } })
            music = shelves
            redraw()
        }
    }

    private fun loadMusicPage(tile: CarTile) {
        if (musicPages.containsKey(tile.id)) return
        scope.launch {
            val shelves = parseShelves(bridge.map("music", mapOf("id" to tile.id)))
            CarArt.preload(context, shelves.flatMap { s -> s.tiles.take(8).map { it.art } })
            musicPages[tile.id] = shelves
            redraw()
        }
    }

    private fun openMusic(tile: CarTile) {
        if (tile.id.startsWith("msg|")) return
        if (!tile.playable) {
            stack.add(Page.Music(tile))
            loadMusicPage(tile)
            pageScroll = 0f
            redraw()
            return
        }
        song = mapOf("playing" to true, "paused" to false, "title" to tile.title, "artist" to tile.subtitle, "art" to tile.art, "positionMs" to 0L)
        songAt = SystemClock.elapsedRealtime()
        stack.clear()
        tab = Tab.NOW
        redraw()
        scope.launch {
            if (bridge.call("musicPlay", mapOf("id" to tile.id)) != true) say(context.getString(R.string.car_unreachable, ""))
            poll()
        }
    }

    private fun musicControl(command: String) {
        val current = song ?: return
        val position = songPositionMs()
        song = when (command) {
            "stop" -> mapOf("playing" to false)
            "play_pause" -> current + mapOf("paused" to (current["paused"] != true), "positionMs" to position)
            else -> current
        }
        songAt = SystemClock.elapsedRealtime()
        redraw()
        scope.launch {
            bridge.call("musicControl", mapOf("command" to command))
            if (command == "next" || command == "previous") poll()
        }
    }

    private fun songPositionMs(): Long {
        val info = song ?: return 0
        val base = (info["positionMs"] as? Number)?.toLong() ?: 0L
        val running = info["playing"] == true && info["paused"] != true
        val at = base + if (running) SystemClock.elapsedRealtime() - songAt else 0L
        val duration = (info["durationMs"] as? Number)?.toLong()
        return if (duration != null && duration > 0) at.coerceAtMost(duration) else at
    }

    private fun play(tile: CarTile, startMs: Long) {
        if (sending != null) return
        sending = tile.id
        say(context.getString(R.string.car_sending, playerName), 40_000)
        val info = details[tile.id]
        scope.launch {
            val ok = bridge.call("play", mapOf("id" to tile.id, "startMs" to startMs)) == true
            sending = null
            if (ok) {
                toast = null
                now = mapOf(
                    "player" to playerName,
                    "playing" to true,
                    "title" to (info?.get("title") ?: tile.title),
                    "episode" to info?.get("episode"),
                    "meta" to (info?.get("meta") ?: tile.meta),
                    "hero" to (info?.get("hero") ?: tile.backdrop ?: tile.art),
                    "logo" to (info?.get("logo") ?: tile.logo),
                    "positionMs" to startMs,
                    "durationMs" to info?.get("durationMs"),
                    "paused" to false,
                )
                nowAt = SystemClock.elapsedRealtime()
                holdPlayingUntil = nowAt + HOLD_MS
                holdStoppedUntil = 0L
                stack.clear()
                tab = Tab.NOW
            } else {
                say(context.getString(R.string.car_unreachable, playerName))
            }
            redraw()
        }
    }

    private fun control(command: String) {
        val current = now ?: return
        val clock = SystemClock.elapsedRealtime()
        val position = positionMs()
        now = when (command) {
            "stop" -> mapOf("player" to current["player"], "playing" to false)
            "play_pause" -> current + mapOf("paused" to (current["paused"] != true), "positionMs" to position)
            "back10" -> current + ("positionMs" to (position - 10_000).coerceAtLeast(0))
            "forward30" -> current + ("positionMs" to position + 30_000)
            else -> current
        }
        nowAt = clock
        if (command == "stop") {
            holdPlayingUntil = 0L
            holdStoppedUntil = clock + HOLD_MS
        }
        redraw()
        scope.launch { bridge.call("control", mapOf("command" to command)) }
    }

    private fun positionMs(): Long {
        val info = now ?: return 0
        val base = (info["positionMs"] as? Number)?.toLong() ?: 0L
        val running = info["playing"] == true && info["paused"] != true
        val elapsed = if (running) SystemClock.elapsedRealtime() - nowAt else 0L
        val duration = (info["durationMs"] as? Number)?.toLong()
        val at = base + elapsed
        return if (duration != null && duration > 0) at.coerceAtMost(duration) else at
    }

    private fun say(text: String, forMs: Long = 3_500) {
        toast = text
        toastUntil = SystemClock.elapsedRealtime() + forMs
        redraw()
    }

    // ---------------------------------------------------------------- navigation

    private fun select(next: Tab) {
        tab = next
        stack.clear()
        pageScroll = 0f
        if (next == Tab.LIBRARY) loadLibrary()
        if (next == Tab.MUSIC) loadMusic()
        if (next == Tab.NOW) poll()
        redraw()
    }

    private fun open(tile: CarTile) {
        when {
            tile.id.startsWith("msg|") -> return
            tile.playable && tile.id.startsWith("lp|") -> {
                stack.add(Page.Detail(tile))
                loadDetail(tile)
            }
            else -> {
                stack.add(Page.Shelf(tile))
                loadPage(tile)
            }
        }
        pageScroll = 0f
        redraw()
    }

    /** Back on a page; false at the top, for the host's own back. */
    fun back(): Boolean {
        if (stack.isEmpty()) return false
        stack.removeAt(stack.size - 1)
        pageScroll = 0f
        redraw()
        return true
    }

    // ---------------------------------------------------------------- input

    fun click(x: Float, y: Float) {
        val dx = (x - originX) / scale
        val dy = (y - originY) / scale
        val hit = hits.lastOrNull { it.r.contains(dx, dy) } ?: return
        hit.row?.let { lastRow = it }
        hit.tap()
    }

    fun scroll(distanceX: Float, distanceY: Float) {
        val dx = distanceX / scale
        val dy = distanceY / scale
        val row = lastRow?.takeIf { rowMax.containsKey(it) } ?: firstRow
        if (kotlin.math.abs(dx) > kotlin.math.abs(dy) && row != null) {
            rowScroll[row] = ((rowScroll[row] ?: 0f) + dx).coerceIn(0f, rowMax[row] ?: 0f)
        } else {
            pageScroll = (pageScroll + dy).coerceIn(0f, pageScrollMax)
        }
        redraw()
    }

    // ---------------------------------------------------------------- drawing

    /** The whole surface in design units, for art that bleeds past the layout. */
    private var bleed = RectF(0f, 0f, 0f, H)

    fun draw(c: Canvas, area: Rect, full: Rect = area) {
        c.drawColor(INK)
        if (area.height() <= 0 || area.width() <= 0) return
        scale = area.height() / H
        originX = area.left.toFloat()
        originY = area.top.toFloat()
        val w = area.width() / scale
        bleed = RectF(
            (full.left - originX) / scale,
            (full.top - originY) / scale,
            (full.right - originX) / scale,
            (full.bottom - originY) / scale,
        )
        hits.clear()
        hitShift = 0f
        firstRow = null
        pageScrollMax = 0f
        c.save()
        c.translate(originX, originY)
        c.scale(scale, scale)
        when (val page = stack.lastOrNull()) {
            is Page.Detail -> drawDetail(c, w, page.tile)
            is Page.Shelf -> drawShelves(c, w, page.tile.title, pages[page.tile.id], page.tile.id)
            is Page.Local -> drawShelves(c, w, page.title, page.shelves, "local")
            is Page.Music -> drawShelves(c, w, page.tile.title, musicPages[page.tile.id], page.tile.id) { openMusic(it) }
            null -> when (tab) {
                Tab.WATCH -> drawWatch(c, w)
                Tab.LIBRARY -> drawLibrary(c, w)
                Tab.MUSIC -> drawMusic(c, w)
                Tab.SEARCH -> drawSearch(c, w)
                Tab.NOW -> drawNow(c, w)
            }
        }
        drawToast(c, w)
        c.restore()
    }

    private fun bitmap(uri: String?): Bitmap? = uri?.let { CarArt.bitmap(context, scope, it) { redraw() } }

    /** How far the page is scrolled while drawing it, so its hit boxes move too. */
    private var hitShift = 0f

    private fun hit(r: RectF, row: String? = null, tap: () -> Unit) {
        hits.add(Hit(RectF(r).apply { offset(0f, hitShift) }, row, tap))
    }

    // ---- shared pieces

    private fun header(c: Canvas, w: Float) {
        p.line(c, "ROXY", 48f, 66f, p.paint(32f, p.display, GOLD, 6f))
        val labels = listOf(
            Tab.WATCH to context.getString(R.string.car_tab_watch),
            Tab.LIBRARY to context.getString(R.string.car_tab_library),
            Tab.MUSIC to context.getString(R.string.car_tab_music),
            Tab.SEARCH to context.getString(R.string.car_tab_search),
            Tab.NOW to context.getString(R.string.car_tab_remote),
        )
        val tp = p.paint(18f, p.semibold, SOFT)
        val widths = labels.map { (t, s) -> tp.measureText(s) + if (t == tab) 52f else 44f }
        val total = widths.sum() + 4f * (labels.size - 1) + 10f
        var x = (w - total) / 2
        val pill = RectF(x, 26f, x + total, 84f)
        p.rect(c, pill, 0x80200A10.toInt(), 29f)
        p.stroke(c, pill, 0x1FF8E9C4, 1f, 29f)
        x += 5f
        labels.forEachIndexed { i, (t, s) ->
            val r = RectF(x, 31f, x + widths[i], 79f)
            if (t == tab) {
                p.rect(c, r, CREAM, 24f)
                p.line(c, s, r.left + 26f, 61f, p.paint(18f, p.bold, BURGUNDY_DEEP))
            } else {
                p.line(c, s, r.left + 22f, 61f, p.paint(18f, p.semibold, SOFT))
            }
            hit(r) { select(t) }
            x += widths[i] + 4f
        }
        chip(c, w)
    }

    /** The car player's chip, top right: which screen plays it. */
    private fun chip(c: Canvas, w: Float) {
        val name = playerName.ifBlank { "—" }
        val tp = p.paint(16f, p.semibold, CREAM)
        val width = tp.measureText(name) + 82f
        val r = RectF(w - 40f - width, 33f, w - 40f, 77f)
        p.rect(c, r, 0x8C120509.toInt(), 22f)
        p.stroke(c, r, alpha(GOLD, .55f), 1f, 22f)
        val icon = RectF(r.left + 18f, r.top + 14f, r.left + 38f, r.top + 27f)
        p.stroke(c, icon, GOLD, 2f, 2f)
        p.rect(c, RectF(icon.centerX() - 5f, icon.bottom + 3f, icon.centerX() + 5f, icon.bottom + 5f), GOLD)
        p.line(c, name, r.left + 46f, r.top + 28f, tp)
        p.circle(c, r.right - 22f, r.centerY(), 4.5f, GREEN)
    }

    private fun backButton(c: Canvas) {
        p.circle(c, 66f, 52f, 26f, GLASS)
        chevron(c, 69f, 52f, 9f, left = true)
        hit(RectF(40f, 26f, 92f, 78f)) { back() }
    }

    private fun chevron(c: Canvas, cx: Float, cy: Float, size: Float, left: Boolean) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 2.6f
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            color = CREAM
        }
        val d = if (left) 1f else -1f
        c.drawPath(Path().apply {
            moveTo(cx + d * size / 2, cy - size)
            lineTo(cx - d * size / 2, cy)
            lineTo(cx + d * size / 2, cy + size)
        }, paint)
    }

    /** A cream or glass pill button. Returns its right edge. */
    private fun button(c: Canvas, x: Float, top: Float, label: String, primary: Boolean, h: Float = 52f, playIcon: Boolean = primary, tap: () -> Unit): Float {
        val tp = if (primary) p.paint(19f, p.bold, BURGUNDY_DEEP) else p.paint(19f, p.semibold, CREAM)
        val iconW = if (playIcon) 30f else 0f
        val r = RectF(x, top, x + tp.measureText(label) + iconW + (if (primary) 60f else 48f), top + h)
        p.rect(c, r, if (primary) CREAM else GLASS, 14f)
        var tx = r.left + (if (primary) 30f else 24f)
        if (playIcon) {
            triangle(c, tx + 2f, r.centerY(), 16f, if (primary) BURGUNDY_DEEP else CREAM)
            tx += iconW
        }
        p.line(c, label, tx, r.centerY() + 7f, tp)
        hit(r, null, tap)
        return r.right
    }

    private fun triangle(c: Canvas, left: Float, cy: Float, size: Float, color: Int) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
        c.drawPath(Path().apply {
            moveTo(left, cy - size / 2)
            lineTo(left + size * 0.85f, cy)
            lineTo(left, cy + size / 2)
            close()
        }, paint)
    }

    private fun eyebrow(c: Canvas, s: String, x: Float, baseline: Float): Float =
        p.line(c, s.uppercase(), x, baseline, p.paint(14f, p.bold, GOLD, 2f), shadow = true)

    /** The title's logo in [box], else its name in the display face. Returns the bottom. */
    private fun titleArt(c: Canvas, logo: String?, title: String, box: RectF, size: Float): Float {
        val bitmap = bitmap(logo)
        if (bitmap != null) return p.contain(c, bitmap, box, alignX = 0f, alignY = 0.5f).bottom
        val tp = p.paint(size, p.display, CREAM)
        tp.setShadowLayer(14f, 0f, 3f, 0x99000000.toInt())
        val h = p.block(c, title, box.left, box.top, box.width(), tp, 2, 1.0f)
        tp.setShadowLayer(0f, 0f, 0f, 0)
        return box.top + h
    }

    private fun meta(c: Canvas, s: String?, x: Float, baseline: Float, maxWidth: Float) {
        if (s.isNullOrBlank()) return
        // The rating in gold, the rest soft, as in the mockups.
        val star = s.startsWith("★")
        val cut = if (star) s.indexOf(" · ").takeIf { it > 0 } ?: s.length else 0
        var x2 = x
        if (star) x2 += p.line(c, s.substring(0, cut), x2, baseline, p.paint(17f, p.semibold, GOLD), shadow = true)
        p.line(c, s.substring(cut), x2, baseline, p.paint(17f, p.medium, SOFT), maxWidth - (x2 - x), shadow = true)
    }

    private fun progressBar(c: Canvas, r: RectF, fraction: Float, color: Int = GOLD) {
        p.rect(c, r, alpha(CREAM, .3f), r.height() / 2)
        if (fraction > 0) p.rect(c, RectF(r.left, r.top, r.left + r.width() * fraction.coerceIn(0f, 1f), r.bottom), color, r.height() / 2)
    }

    /** A 16:9 card: backdrop, logo bottom left, progress, an "On Sienna" badge. */
    private fun card(c: Canvas, tile: CarTile, r: RectF, focused: Boolean) {
        if (focused) p.stroke(c, RectF(r.left - 6f, r.top - 6f, r.right + 6f, r.bottom + 6f), CREAM, 3f, 18f)
        p.cover(c, bitmap(tile.backdrop ?: tile.art), r, 14f)
        c.save()
        c.clipPath(Path().apply { addRoundRect(r, 14f, 14f, Path.Direction.CW) })
        p.fade(c, r, 0x00000000, 0xC0000000.toInt(), horizontal = false, start = .4f, end = 1f)
        c.restore()
        val hasBar = tile.progress != null && tile.progress > 0
        val bottom = r.bottom - if (hasBar) 22f else 14f
        val logo = bitmap(tile.logo)
        if (tile.backdrop != null && logo != null) {
            p.contain(c, logo, RectF(r.left + 14f, bottom - 46f, r.left + 14f + r.width() * .58f, bottom))
        } else if (tile.backdrop != null || tile.art == null) {
            p.line(c, tile.title, r.left + 14f, bottom - 4f, p.paint(22f, p.display, CREAM), r.width() - 28f, shadow = true)
        }
        if (hasBar) progressBar(c, RectF(r.left + 14f, r.bottom - 14f, r.right - 14f, r.bottom - 10f), tile.progress!!.toFloat())
        if (tile.onPlayer) {
            val label = context.getString(R.string.car_on, playerName).uppercase()
            val tp = p.paint(12f, p.bold, CREAM, 0.5f)
            val bw = tp.measureText(label) + 16f
            val b = RectF(r.right - 12f - bw, r.top + 10f, r.right - 12f, r.top + 32f)
            p.rect(c, b, 0xB3120509.toInt(), 6f)
            p.line(c, label, b.left + 8f, b.bottom - 6f, tp)
        }
    }

    /** Album-style: square art with the title and artist underneath. */
    private fun squareCard(c: Canvas, tile: CarTile, r: RectF) {
        val art = RectF(r.left, r.top, r.right, r.top + r.width())
        val bmp = bitmap(tile.art)
        p.cover(c, bmp, art, 12f, placeholder = BURGUNDY_DEEP)
        if (bmp == null) p.block(c, tile.title, art.left + 12f, art.top + 14f, art.width() - 24f, p.paint(18f, p.display, CREAM), 4, 1.05f)
        p.line(c, tile.title, r.left, art.bottom + 20f, p.paint(15f, p.semibold, CREAM), r.width())
        tile.subtitle?.takeIf { it.isNotBlank() }?.let {
            p.line(c, it, r.left, art.bottom + 40f, p.paint(13f, p.medium, SOFT), r.width())
        }
    }

    private fun poster(c: Canvas, tile: CarTile, r: RectF) {
        val art = bitmap(tile.poster ?: tile.art)
        p.cover(c, art, r, 12f)
        if (art == null) p.block(c, tile.title, r.left + 10f, r.top + 12f, r.width() - 20f, p.paint(18f, p.display, CREAM), 4, 1.05f)
        if (tile.progress != null && tile.progress > 0) progressBar(c, RectF(r.left + 10f, r.bottom - 12f, r.right - 10f, r.bottom - 8f), tile.progress.toFloat())
    }

    /** A titled row of cards that scrolls sideways. Returns its bottom. */
    private fun row(c: Canvas, w: Float, key: String, title: String, tiles: List<CarTile>, top: Float, focused: CarTile?, onTap: (CarTile) -> Unit): Float {
        val square = tiles.all { it.square }
        val posters = !square && tiles.none { it.backdrop != null } && tiles.any { it.poster != null || it.art != null }
        val cw = when { square -> 150f; posters -> 118f; else -> 272f }
        val ch = when { square -> 200f; posters -> 177f; else -> 153f }
        val gap = if (posters) 18f else 22f
        if (title.isNotBlank()) p.line(c, title, 48f, top + 18f, p.paint(18f, p.bold, CREAM))
        val cardTop = top + 30f
        if (firstRow == null) firstRow = key
        val content = tiles.size * (cw + gap) - gap
        val viewport = w - 48f - 40f
        rowMax[key] = (content - viewport).coerceAtLeast(0f)
        val offset = (rowScroll[key] ?: 0f).coerceIn(0f, rowMax[key] ?: 0f)
        tiles.forEachIndexed { i, tile ->
            val x = 48f + i * (cw + gap) - offset
            if (x + cw < 0 || x > w) return@forEachIndexed
            val r = RectF(x, cardTop, x + cw, cardTop + ch)
            when {
                square -> squareCard(c, tile, r)
                posters -> poster(c, tile, r)
                else -> card(c, tile, r, tile.id == focused?.id)
            }
            hit(r, key) { onTap(tile) }
        }
        // Edge arrows for a row longer than the screen.
        if (offset > 0) arrow(c, 22f, cardTop + ch / 2, left = true) { rowScroll[key] = (offset - viewport * .8f).coerceAtLeast(0f); lastRow = key; redraw() }
        if (offset < (rowMax[key] ?: 0f)) arrow(c, w - 22f, cardTop + ch / 2, left = false) { rowScroll[key] = (offset + viewport * .8f).coerceAtMost(rowMax[key] ?: 0f); lastRow = key; redraw() }
        return cardTop + ch
    }

    private fun arrow(c: Canvas, cx: Float, cy: Float, left: Boolean, tap: () -> Unit) {
        p.circle(c, cx, cy, 22f, 0xCC120509.toInt())
        chevron(c, cx + if (left) 2f else -2f, cy, 7f, left)
        hit(RectF(cx - 26f, cy - 34f, cx + 26f, cy + 34f), null, tap)
    }

    // ---- Watch

    private fun drawWatch(c: Canvas, w: Float) {
        val rows = rows()
        val hero = selected ?: rows.firstOrNull()?.tiles?.firstOrNull()
        val shift = -pageScroll
        if (hero != null) {
            val heroBox = RectF(bleed.left, bleed.top + shift, bleed.right, bleed.bottom + shift)
            p.cover(c, bitmap(hero.backdrop ?: hero.art), heroBox, alignY = .3f, placeholder = INK)
            p.fade(c, heroBox, alpha(INK, .95f), 0x00120509, horizontal = true, start = 0f, end = .62f)
            p.fade(c, heroBox, 0x00120509, INK, horizontal = false, start = .44f, end = 1f)
            p.fade(c, heroBox, alpha(INK, .6f), 0x00120509, horizontal = false, start = 0f, end = .22f)
        }
        if (home == null) {
            header(c, w)
            p.line(c, context.getString(R.string.car_loading), 48f, 300f, p.paint(20f, p.medium, SOFT))
            return
        }
        if (hero == null) {
            header(c, w)
            p.block(c, context.getString(if (player == null) R.string.car_no_player else R.string.car_empty), 48f, 200f, w - 96f, p.paint(22f, p.medium, SOFT), 3)
            return
        }
        c.save()
        c.translate(0f, shift)
        hitShift = shift
        val top = 100f
        when {
            hero.progress != null && hero.progress > 0 -> {
                val x = 48f + eyebrow(c, context.getString(R.string.car_continue), 48f, top + 14f) + 12f
                progressBar(c, RectF(x, top + 6f, x + 120f, top + 10f), hero.progress.toFloat())
                hero.subtitle?.let { p.line(c, it, x + 132f, top + 14f, p.paint(14f, p.semibold, SOFT), shadow = true) }
            }
            hero.onPlayer -> eyebrow(c, context.getString(R.string.car_on, playerName), 48f, top + 14f)
            else -> eyebrow(c, context.getString(R.string.car_up_next), 48f, top + 14f)
        }
        val titleBottom = titleArt(c, hero.logo, hero.title, RectF(48f, top + 26f, 48f + 340f, top + 136f), 60f)
        meta(c, hero.meta ?: hero.subtitle, 48f, titleBottom + 30f, 560f)
        val buttonsTop = titleBottom + 48f
        if (hero.playable) {
            val resume = hero.progress != null && hero.progress > 0
            val right = button(c, 48f, buttonsTop, context.getString(if (resume) R.string.car_resume_on else R.string.car_play_on, playerName), true) {
                playFrom(hero, resume)
            }
            button(c, right + 12f, buttonsTop, context.getString(R.string.car_more_info), false, playIcon = false) { open(hero) }
        } else {
            button(c, 48f, buttonsTop, context.getString(R.string.car_episodes), true, playIcon = false) { open(hero) }
        }
        var y = H - 24f - 183f
        rows.forEachIndexed { i, shelf ->
            val bottom = row(c, w, "watch$i", shelf.title, shelf.tiles, y, selected) { tile ->
                if (tile.id == selected?.id) open(tile) else {
                    selected = tile
                    redraw()
                }
            }
            y = bottom + 30f
        }
        c.restore()
        hitShift = 0f
        pageScrollMax = (y - 30f + 24f - H).coerceAtLeast(0f)
        // The header stays put over the scrolling page.
        if (pageScroll > 0) p.fade(c, RectF(bleed.left, bleed.top, bleed.right, 120f), INK, 0x00120509, horizontal = false, start = .5f, end = 1f)
        header(c, w)
    }

    /** Plays, from where it was left when [resume] and the server knows where. */
    private fun playFrom(tile: CarTile, resume: Boolean) {
        val known = details[tile.id]?.get("resumeMs") as? Number
        if (!resume || known != null) {
            play(tile, if (resume) known!!.toLong() else 0L)
            return
        }
        scope.launch {
            val info = bridge.map("detail", mapOf("id" to tile.id))
            if (info != null) details[tile.id] = info
            play(tile, (info?.get("resumeMs") as? Number)?.toLong() ?: 0L)
        }
    }

    // ---- Title page

    private fun drawDetail(c: Canvas, w: Float, tile: CarTile) {
        val info = details[tile.id]
        val box = RectF(bleed)
        p.cover(c, bitmap(info?.get("hero") as? String ?: tile.backdrop ?: tile.art), box, alignY = .3f, placeholder = INK)
        p.fade(c, box, alpha(INK, .97f), 0x00120509, horizontal = true, start = 0f, end = .68f)
        p.fade(c, box, 0x00120509, alpha(INK, .9f), horizontal = false, start = .65f, end = 1f)
        backButton(c)
        chip(c, w)
        val type = info?.get("type") as? String
        val kind = when (type) {
            "Episode" -> context.getString(R.string.car_kind_episode)
            "Series" -> context.getString(R.string.car_kind_show)
            else -> context.getString(R.string.car_kind_movie)
        }
        eyebrow(c, if (tile.onPlayer) "$kind · ${context.getString(R.string.car_downloaded_on, playerName)}" else kind, 48f, 118f)
        val title = info?.get("title") as? String ?: tile.title
        var y = titleArt(c, info?.get("logo") as? String ?: tile.logo, title, RectF(48f, 132f, 448f, 262f), 64f)
        (info?.get("episode") as? String)?.let {
            p.line(c, it, 48f, y + 30f, p.paint(20f, p.semibold, CREAM), 600f, shadow = true)
            y += 34f
        }
        meta(c, info?.get("meta") as? String ?: tile.meta, 48f, y + 30f, 600f)
        y += 48f
        (info?.get("overview") as? String)?.takeIf { it.isNotBlank() }?.let {
            y += p.block(c, it, 48f, y, 600f, p.paint(18f, p.medium, SOFT), if (info["episode"] != null) 3 else 4) + 18f
        }
        val resumeMs = (info?.get("resumeMs") as? Number)?.toLong()
        val label = when {
            sending == tile.id -> context.getString(R.string.car_sending, playerName)
            resumeMs != null -> context.getString(R.string.car_resume_on, playerName)
            else -> context.getString(R.string.car_play_on, playerName)
        }
        val right = button(c, 48f, y.coerceAtMost(H - 90f), label, true, h = 56f) { play(tile, resumeMs ?: 0L) }
        if (resumeMs != null && sending != tile.id) {
            button(c, right + 12f, y.coerceAtMost(H - 90f), context.getString(R.string.car_from_start), false, h = 56f, playIcon = false) { play(tile, 0L) }
        }
    }

    // ---- Pages behind tiles (Movies, a letter, a show's episodes)

    private fun drawShelves(c: Canvas, w: Float, title: String, shelves: List<CarShelf>?, key: String, onTap: (CarTile) -> Unit = { open(it) }) {
        c.drawColor(INK)
        val glow = RectF(bleed)
        p.fade(c, glow, 0xFF2E0B16.toInt(), INK, horizontal = false, start = 0f, end = .6f)
        val shift = -pageScroll
        c.save()
        c.translate(0f, shift)
        hitShift = shift
        var y = 112f
        if (shelves == null) {
            p.line(c, context.getString(R.string.car_loading), 48f, y + 40f, p.paint(20f, p.medium, SOFT))
        } else if (shelves.all { it.tiles.isEmpty() }) {
            p.line(c, context.getString(R.string.car_empty), 48f, y + 40f, p.paint(20f, p.medium, SOFT))
        }
        shelves.orEmpty().forEachIndexed { i, shelf ->
            val tiles = shelf.tiles.filter { !it.id.startsWith("msg|") }
            if (tiles.isEmpty()) return@forEachIndexed
            if (tiles.all { it.isLetter }) {
                y = letters(c, w, shelf.title, tiles, y)
            } else {
                y = row(c, w, "$key$i", shelf.title, tiles, y, null, onTap) + 34f
            }
        }
        c.restore()
        hitShift = 0f
        pageScrollMax = (y + 10f - H).coerceAtLeast(0f)
        p.rect(c, RectF(bleed.left, bleed.top, bleed.right, 100f), INK)
        p.fade(c, RectF(bleed.left, 100f, bleed.right, 128f), INK, 0x00120509, horizontal = false)
        backButton(c)
        p.line(c, title, 116f, 66f, p.paint(36f, p.display, CREAM), w - 116f - 260f)
        chip(c, w)
    }

    private fun letters(c: Canvas, w: Float, title: String, tiles: List<CarTile>, top: Float): Float {
        eyebrow(c, title.ifBlank { context.getString(R.string.car_jump) }, 48f, top + 14f)
        var x = 48f
        var y = top + 30f
        for (tile in tiles) {
            if (x + 48f > w - 40f) {
                x = 48f
                y += 56f
            }
            val r = RectF(x, y, x + 48f, y + 48f)
            p.circle(c, r.centerX(), r.centerY(), 24f, 0x1FF8E9C4)
            val tp = p.paint(18f, p.bold, CREAM)
            val label = tile.title.take(1)
            p.line(c, label, r.centerX() - tp.measureText(label) / 2, r.centerY() + 7f, tp)
            hit(r) { open(tile) }
            x += 56f
        }
        return y + 48f + 34f
    }

    // ---- Library

    private fun drawLibrary(c: Canvas, w: Float) {
        p.fade(c, RectF(bleed), 0xFF2E0B16.toInt(), INK, horizontal = false, start = 0f, end = .6f)
        header(c, w)
        val all = home.orEmpty().flatMap { it.tiles }
        val categories = all.filter { it.isCategory }.toMutableList<Any>()
        val onPlayer = all.filter { it.onPlayer }
        if (onPlayer.isNotEmpty()) categories.add("onPlayer")
        val backdrops = all.mapNotNull { it.backdrop }.distinct()
        val gap = 22f
        val tw = (w - 96f - gap * 3) / 4
        categories.take(4).forEachIndexed { i, cat ->
            val r = RectF(48f + i * (tw + gap), 106f, 48f + i * (tw + gap) + tw, 302f)
            val (title, sub) = when (cat) {
                is CarTile -> cat.title to when {
                    cat.id.endsWith("|movies") -> context.getString(R.string.car_sub_movies)
                    cat.id.endsWith("|shows") -> context.getString(R.string.car_sub_shows)
                    else -> context.getString(R.string.car_sub_favorites)
                }
                else -> context.getString(R.string.car_on, playerName) to context.getString(R.string.car_sub_on_player)
            }
            marquee(c, r, bitmap(backdrops.getOrNull(i)), title, sub)
            hit(r) {
                if (cat is CarTile) open(cat) else {
                    stack.add(Page.Local(title, listOf(CarShelf("", onPlayer))))
                    pageScroll = 0f
                    redraw()
                }
            }
        }
        val shelf = library ?: return
        eyebrow(c, shelf.title, 48f, 346f)
        row(c, w, "library", "", shelf.tiles.map { it.copy(backdrop = null) }, 334f, null) { open(it) }
    }

    /** A category tile: art under burgundy, gold bulbs top and bottom, as on the marquee. */
    private fun marquee(c: Canvas, r: RectF, art: Bitmap?, title: String, sub: String) {
        p.cover(c, art, r, 18f, placeholder = BURGUNDY_DEEP)
        c.save()
        c.clipPath(Path().apply { addRoundRect(r, 18f, 18f, Path.Direction.CW) })
        p.fade(c, r, alpha(BURGUNDY_LIGHT, .55f), alpha(BURGUNDY_DEEP, .95f), horizontal = false)
        c.restore()
        var x = r.left + 24f
        while (x < r.right - 16f) {
            p.circle(c, x, r.top + 12f, 2.6f, GOLD)
            p.circle(c, x, r.bottom - 12f, 2.6f, GOLD)
            x += 18f
        }
        p.line(c, title, r.left + 24f, r.bottom - 56f, p.paint(36f, p.display, CREAM), r.width() - 48f)
        p.line(c, sub, r.left + 24f, r.bottom - 30f, p.paint(15f, p.medium, 0xFFEBCB91.toInt()), r.width() - 48f)
    }

    // ---- Search

    private fun drawSearch(c: Canvas, w: Float) {
        p.fade(c, RectF(bleed), 0xFF2E0B16.toInt(), INK, horizontal = false, start = 0f, end = .6f)
        header(c, w)
        val field = RectF(48f, 106f, w - 48f - 80f, 170f)
        p.rect(c, field, 0x1FF8E9C4, 32f)
        searchGlyph(c, field.left + 34f, field.centerY())
        if (query.isBlank()) {
            p.line(c, context.getString(R.string.car_search_hint), field.left + 62f, field.centerY() + 8f, p.paint(22f, p.medium, alpha(SOFT, .7f)))
        } else {
            p.line(c, query, field.left + 62f, field.centerY() + 8f, p.paint(22f, p.semibold, CREAM), field.width() - 90f)
        }
        hit(field) { askForSearch() }
        val mic = RectF(w - 48f - 64f, 106f, w - 48f, 170f)
        p.circle(c, mic.centerX(), mic.centerY(), 48f, alpha(GOLD, .1f))
        p.circle(c, mic.centerX(), mic.centerY(), 40f, alpha(GOLD, .22f))
        p.circle(c, mic.centerX(), mic.centerY(), 32f, GOLD)
        micGlyph(c, mic.centerX(), mic.centerY())
        hit(mic) { askForSearch() }

        val found = results
        when {
            searching -> p.line(c, context.getString(R.string.car_searching), 48f, 230f, p.paint(20f, p.medium, SOFT))
            found == null -> p.block(c, context.getString(R.string.car_search_tip), 48f, 210f, 620f, p.paint(18f, p.medium, SOFT), 3)
            found.isEmpty() -> p.line(c, context.getString(R.string.car_no_results), 48f, 230f, p.paint(20f, p.medium, SOFT))
            else -> searchResults(c, w, found)
        }
    }

    private fun searchResults(c: Canvas, w: Float, found: List<CarTile>) {
        val top = found.first()
        val r = RectF(48f, 196f, 688f, 526f)
        p.stroke(c, RectF(r.left - 6f, r.top - 6f, r.right + 6f, r.bottom + 6f), CREAM, 3f, 24f)
        val wide = bitmap(top.backdrop)
        p.cover(c, wide ?: bitmap(top.poster ?: top.art), r, 20f, placeholder = BURGUNDY_DEEP)
        c.save()
        c.clipPath(Path().apply { addRoundRect(r, 20f, 20f, Path.Direction.CW) })
        p.fade(c, r, alpha(INK, .35f), alpha(INK, .92f), horizontal = true)
        c.restore()
        val posterBox = RectF(r.left + 24f, r.top + 24f, r.left + 212f, r.top + 306f)
        p.cover(c, bitmap(top.poster ?: top.art), posterBox, 12f)
        val x = posterBox.right + 24f
        val width = r.right - 24f - x
        eyebrow(c, context.getString(R.string.car_top_result), x, r.top + 44f)
        val bottom = titleArt(c, top.logo, top.title, RectF(x, r.top + 58f, x + width, r.top + 148f), 46f)
        meta(c, top.meta, x, bottom + 28f, width)
        top.subtitle?.let { p.block(c, it, x, bottom + 42f, width, p.paint(16f, p.medium, SOFT), 2) }
        if (top.playable) {
            button(c, x, r.bottom - 76f, context.getString(R.string.car_play_on, playerName), true) { playFrom(top, top.progress != null && top.progress > 0) }
        } else {
            button(c, x, r.bottom - 76f, context.getString(R.string.car_episodes), true, playIcon = false) { open(top) }
        }
        hit(RectF(r.left, r.top, x, r.bottom)) { open(top) }

        val lx = r.right + 28f
        eyebrow(c, context.getString(R.string.car_more), lx, 210f)
        found.drop(1).take(3).forEachIndexed { i, tile ->
            val rr = RectF(lx, 226f + i * 104f, w - 48f, 318f + i * 104f)
            p.rect(c, rr, 0x12F8E9C4, 16f)
            val art = RectF(rr.left + 10f, rr.top + 8f, rr.left + 60f, rr.bottom - 8f)
            p.cover(c, bitmap(tile.poster ?: tile.art), art, 8f)
            p.line(c, tile.title, art.right + 18f, rr.top + 40f, p.paint(20f, p.bold, CREAM), rr.right - art.right - 36f)
            (tile.meta ?: tile.subtitle)?.let { p.line(c, it, art.right + 18f, rr.top + 66f, p.paint(15f, p.medium, SOFT), rr.right - art.right - 36f) }
            hit(rr) { open(tile) }
        }
    }

    private fun glyphPaint(color: Int, width: Float) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = width
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        this.color = color
    }

    private fun searchGlyph(c: Canvas, cx: Float, cy: Float) {
        val g = glyphPaint(SOFT, 2.4f)
        c.drawCircle(cx - 2f, cy - 2f, 8f, g)
        c.drawLine(cx + 4f, cy + 4f, cx + 10f, cy + 10f, g)
    }

    private fun micGlyph(c: Canvas, cx: Float, cy: Float) {
        val g = glyphPaint(BURGUNDY_DEEP, 2.6f)
        c.drawRoundRect(RectF(cx - 5f, cy - 14f, cx + 5f, cy + 4f), 5f, 5f, g)
        c.drawArc(RectF(cx - 11f, cy - 8f, cx + 11f, cy + 10f), 0f, 180f, false, g)
        c.drawLine(cx, cy + 10f, cx, cy + 15f, g)
    }

    // ---- Music

    private fun drawMusic(c: Canvas, w: Float) {
        p.fade(c, RectF(bleed), 0xFF2E0B16.toInt(), INK, horizontal = false, start = 0f, end = .6f)
        val shelves = music
        val shift = -pageScroll
        c.save()
        c.translate(0f, shift)
        hitShift = shift
        var y = 112f
        if (shelves == null) {
            p.line(c, context.getString(R.string.car_loading), 48f, y + 40f, p.paint(20f, p.medium, SOFT))
        } else if (shelves.all { it.tiles.isEmpty() }) {
            p.line(c, context.getString(R.string.car_empty), 48f, y + 40f, p.paint(20f, p.medium, SOFT))
        }
        shelves.orEmpty().forEachIndexed { i, shelf ->
            val tiles = shelf.tiles.filter { !it.id.startsWith("msg|") }
            if (tiles.isEmpty()) return@forEachIndexed
            y = row(c, w, "music$i", shelf.title, tiles, y, null) { openMusic(it) } + 30f
        }
        c.restore()
        hitShift = 0f
        pageScrollMax = (y + 10f - H).coerceAtLeast(0f)
        p.rect(c, RectF(bleed.left, bleed.top, bleed.right, 100f), INK)
        p.fade(c, RectF(bleed.left, 100f, bleed.right, 128f), INK, 0x00120509, horizontal = false)
        header(c, w)
    }

    /** Now Playing for music on the car's speakers. */
    private fun drawSong(c: Canvas, w: Float) {
        val info = song ?: return
        val box = RectF(bleed)
        val art = bitmap(info["art"] as? String)
        if (art != null) {
            p.cover(c, art, RectF(box.left - 80f, box.top - 80f, box.right + 80f, box.bottom + 80f), placeholder = INK)
            p.rect(c, box, alpha(INK, .86f))
        } else {
            p.fade(c, box, 0xFF2E0B16.toInt(), INK, horizontal = false, start = 0f, end = .6f)
        }
        header(c, w)
        val paused = info["paused"] == true
        val cover = RectF(48f, 112f, 48f + 340f, 112f + 340f)
        p.cover(c, art, cover, 18f, placeholder = BURGUNDY_DEEP)
        val position = songPositionMs()
        val duration = (info["durationMs"] as? Number)?.toLong()
        val fraction = if (duration != null && duration > 0) position.toFloat() / duration else 0f
        val bar = RectF(cover.left, cover.bottom + 20f, cover.right, cover.bottom + 28f)
        progressBar(c, bar, fraction, CREAM)
        val tp = p.paint(16f, p.semibold, SOFT)
        p.line(c, clock(position), bar.left, bar.bottom + 28f, tp)
        if (duration != null && duration > 0) {
            val rest = "−" + clock(duration - position)
            p.line(c, rest, bar.right - tp.measureText(rest), bar.bottom + 28f, tp)
        }

        val x = cover.right + 52f
        val width = w - x - 48f
        eyebrow(c, context.getString(R.string.car_music_here).uppercase(), x, 140f)
        val title = info["title"] as? String ?: ""
        p.block(c, title, x, 156f, width, p.paint(44f, p.display, CREAM), 2, 1.02f)
        val lines = if (p.paint(44f, p.display, CREAM).measureText(title) > width) 2 else 1
        val by = 156f + lines * 46f
        val byline = listOfNotNull(info["artist"] as? String, info["album"] as? String).filter { it.isNotBlank() }.joinToString(" · ")
        if (byline.isNotEmpty()) p.line(c, byline, x, by + 30f, p.paint(20f, p.semibold, SOFT), width)

        val cy = by + 130f
        round(c, x + 42f, cy, 42f, GLASS) { skipGlyph(c, x + 42f, cy, back = true) }
        hit(RectF(x, cy - 42f, x + 84f, cy + 42f)) { musicControl("previous") }
        val px = x + 84f + 34f + 56f
        round(c, px, cy, 56f, CREAM) {
            if (paused) triangle(c, px - 12f, cy, 34f, BURGUNDY_DEEP) else {
                p.rect(c, RectF(px - 13f, cy - 17f, px - 5f, cy + 17f), BURGUNDY_DEEP, 2f)
                p.rect(c, RectF(px + 5f, cy - 17f, px + 13f, cy + 17f), BURGUNDY_DEEP, 2f)
            }
        }
        hit(RectF(px - 56f, cy - 56f, px + 56f, cy + 56f)) { musicControl("play_pause") }
        val fx = px + 56f + 34f + 42f
        round(c, fx, cy, 42f, GLASS) { skipGlyph(c, fx, cy, back = false) }
        hit(RectF(fx - 42f, cy - 42f, fx + 42f, cy + 42f)) { musicControl("next") }

        val stopTop = cy + 56f + 26f
        val tpS = p.paint(17f, p.semibold, CREAM)
        val sl = context.getString(R.string.car_stop)
        val sr = RectF(x, stopTop, x + tpS.measureText(sl) + 70f, stopTop + 56f)
        p.rect(c, sr, GLASS, 14f)
        p.rect(c, RectF(sr.left + 22f, sr.centerY() - 8f, sr.left + 38f, sr.centerY() + 8f), CREAM, 3f)
        p.line(c, sl, sr.left + 50f, sr.centerY() + 6f, tpS)
        hit(sr) { musicControl("stop") }
    }

    /** Previous / next track: a bar and two triangles. */
    private fun skipGlyph(c: Canvas, cx: Float, cy: Float, back: Boolean) {
        val d = if (back) -1f else 1f
        p.rect(c, RectF(cx + d * 12f - 2f, cy - 11f, cx + d * 12f + 2f, cy + 11f), CREAM, 1f)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = CREAM }
        for (offset in listOf(0f, -11f)) {
            val tip = cx + d * (10f + offset)
            c.drawPath(Path().apply {
                moveTo(tip, cy)
                lineTo(tip - d * 11f, cy - 11f)
                lineTo(tip - d * 11f, cy + 11f)
                close()
            }, fill)
        }
    }

    // ---- Now Playing

    private fun drawNow(c: Canvas, w: Float) {
        if (showsSong) return drawSong(c, w)
        val info = now
        val playing = info?.get("playing") == true
        val heroUri = info?.get("hero") as? String
        val hero = if (playing) bitmap(heroUri) else null
        val box = RectF(bleed)
        if (hero != null) {
            // The picture, dimmed, as the room light behind the remote.
            p.cover(c, hero, RectF(box.left - 60f, box.top - 60f, box.right + 60f, box.bottom + 60f), placeholder = INK)
            p.rect(c, box, alpha(INK, .82f))
        } else {
            p.fade(c, box, 0xFF2E0B16.toInt(), INK, horizontal = false, start = 0f, end = .6f)
        }
        header(c, w)
        if (info == null) {
            p.line(c, context.getString(R.string.car_loading), 48f, 300f, p.paint(20f, p.medium, SOFT))
            return
        }
        if (!playing) {
            val msg = if (playerName.isBlank()) context.getString(R.string.car_nothing_playing_plain)
            else context.getString(R.string.car_nothing_playing, playerName)
            val tp = p.paint(30f, p.display, CREAM)
            p.line(c, msg, (w - tp.measureText(msg)) / 2, 280f, tp)
            val label = context.getString(R.string.car_browse)
            val bw = p.paint(19f, p.bold, BURGUNDY_DEEP).measureText(label) + 60f
            button(c, (w - bw) / 2, 316f, label, true, playIcon = false) { select(Tab.WATCH) }
            return
        }
        val paused = info["paused"] == true
        val position = positionMs()
        val duration = (info["durationMs"] as? Number)?.toLong()

        // The card shrinks on narrower screens so the controls always fit.
        val cardW = (w * .42f).coerceIn(420f, 620f)
        val card = RectF(48f, 108f, 48f + cardW, 108f + cardW * 9f / 16f)
        p.cover(c, hero, card, 20f, placeholder = BURGUNDY_DEEP)
        val label = context.getString(R.string.car_rear_screen).uppercase()
        val lp = p.paint(13f, p.bold, CREAM, 1f)
        val lr = RectF(card.left + 18f, card.top + 16f, card.left + 18f + lp.measureText(label) + 40f, card.top + 48f)
        p.rect(c, lr, 0xA6120509.toInt(), 16f)
        p.circle(c, lr.left + 18f, lr.centerY(), 4f, GREEN)
        p.line(c, label, lr.left + 30f, lr.centerY() + 5f, lp)

        val fraction = if (duration != null && duration > 0) position.toFloat() / duration else 0f
        val bar = RectF(card.left, card.bottom + 20f, card.right, card.bottom + 28f)
        progressBar(c, bar, fraction, CREAM)
        p.circle(c, bar.left + bar.width() * fraction.coerceIn(0f, 1f), bar.centerY(), 9f, CREAM)
        val tp = p.paint(16f, p.semibold, SOFT)
        p.line(c, clock(position), bar.left, bar.bottom + 28f, tp)
        if (duration != null && duration > 0) {
            val rest = "−" + clock(duration - position)
            p.line(c, rest, bar.right - tp.measureText(rest), bar.bottom + 28f, tp)
        }

        val x = card.right + 52f
        eyebrow(c, context.getString(if (paused) R.string.car_paused_on else R.string.car_playing_on, playerName), x, 126f)
        var y = titleArt(c, info["logo"] as? String, info["title"] as? String ?: "", RectF(x, 140f, x + 300f, 224f), 52f)
        (info["episode"] as? String)?.let {
            p.line(c, it, x, y + 28f, p.paint(19f, p.semibold, CREAM), w - x - 48f)
            y += 30f
        }
        val ends = if (duration != null && duration > position) {
            context.getString(R.string.car_ends_at, DateFormat.getTimeFormat(context).format(Date(System.currentTimeMillis() + duration - position)))
        } else null
        meta(c, listOfNotNull((info["meta"] as? String)?.takeIf { it.isNotBlank() }, ends).joinToString(" · "), x, y + 30f, w - x - 48f)

        val cy = y + 120f
        round(c, x + 42f, cy, 42f, GLASS) { seekGlyph(c, x + 42f, cy, back = true) }
        hit(RectF(x, cy - 42f, x + 84f, cy + 42f)) { control("back10") }
        val px = x + 84f + 34f + 56f
        round(c, px, cy, 56f, CREAM) {
            if (paused) triangle(c, px - 12f, cy, 34f, BURGUNDY_DEEP) else {
                p.rect(c, RectF(px - 13f, cy - 17f, px - 5f, cy + 17f), BURGUNDY_DEEP, 2f)
                p.rect(c, RectF(px + 5f, cy - 17f, px + 13f, cy + 17f), BURGUNDY_DEEP, 2f)
            }
        }
        hit(RectF(px - 56f, cy - 56f, px + 56f, cy + 56f)) { control("play_pause") }
        val fx = px + 56f + 34f + 42f
        round(c, fx, cy, 42f, GLASS) { seekGlyph(c, fx, cy, back = false) }
        hit(RectF(fx - 42f, cy - 42f, fx + 42f, cy + 42f)) { control("forward30") }

        val stopTop = cy + 56f + 26f
        val tpS = p.paint(17f, p.semibold, CREAM)
        val sl = context.getString(R.string.car_stop)
        val sr = RectF(x, stopTop, x + tpS.measureText(sl) + 70f, stopTop + 56f)
        p.rect(c, sr, GLASS, 14f)
        p.rect(c, RectF(sr.left + 22f, sr.centerY() - 8f, sr.left + 38f, sr.centerY() + 8f), CREAM, 3f)
        p.line(c, sl, sr.left + 50f, sr.centerY() + 6f, tpS)
        hit(sr) { control("stop") }
    }

    private inline fun round(c: Canvas, cx: Float, cy: Float, r: Float, color: Int, glyph: () -> Unit) {
        p.circle(c, cx, cy, r, color)
        glyph()
    }

    private fun seekGlyph(c: Canvas, cx: Float, cy: Float, back: Boolean) {
        val g = glyphPaint(CREAM, 2.4f)
        val arc = RectF(cx - 18f, cy - 18f, cx + 18f, cy + 18f)
        if (back) {
            c.drawArc(arc, 200f, 300f, false, g)
            c.drawLine(cx - 17f, cy - 6f, cx - 17f, cy - 15f, g)
            c.drawLine(cx - 17f, cy - 6f, cx - 8f, cy - 6f, g)
        } else {
            c.drawArc(arc, -20f, -300f, false, g)
            c.drawLine(cx + 17f, cy - 6f, cx + 17f, cy - 15f, g)
            c.drawLine(cx + 17f, cy - 6f, cx + 8f, cy - 6f, g)
        }
        val tp = p.paint(13f, p.bold, CREAM)
        val n = if (back) "10" else "30"
        p.line(c, n, cx - tp.measureText(n) / 2, cy + 5f, tp)
    }

    private fun drawToast(c: Canvas, w: Float) {
        val text = toast ?: return
        if (SystemClock.elapsedRealtime() > toastUntil) {
            toast = null
            return
        }
        val tp = p.paint(18f, p.semibold, CREAM)
        val tw = tp.measureText(text) + 56f
        val r = RectF((w - tw) / 2, H - 92f, (w + tw) / 2, H - 40f)
        p.rect(c, r, 0xE6120509.toInt(), 26f)
        p.stroke(c, r, alpha(GOLD, .5f), 1f, 26f)
        p.line(c, text, r.left + 28f, r.centerY() + 6f, tp)
    }

    companion object {
        private const val H = 600f
        private const val HOLD_MS = 25_000L
        private const val GAP_MS = 15_000L

        fun clock(ms: Long): String {
            val total = ms.coerceAtLeast(0) / 1000
            val h = total / 3600
            val m = (total % 3600) / 60
            val s = total % 60
            return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
        }
    }
}
