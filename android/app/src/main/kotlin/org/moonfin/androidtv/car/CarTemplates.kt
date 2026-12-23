package org.moonfin.androidtv.car

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.CarIcon
import androidx.car.app.model.GridItem
import androidx.car.app.model.GridTemplate
import androidx.car.app.model.Header
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SectionedItemList
import androidx.car.app.model.Template
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import org.moonfin.androidtv.R

/** A screen that draws CarRemoteBridge's shelves and loads their art. */
abstract class RoxyScreen(carContext: CarContext, val bridge: CarBridge) : Screen(carContext) {
    private var redrawQueued = false

    /** One redraw for a burst of art arriving. */
    protected fun redrawSoon() {
        if (redrawQueued) return
        redrawQueued = true
        lifecycleScope.launch {
            kotlinx.coroutines.delay(300)
            redrawQueued = false
            invalidate()
        }
    }

    /** When false, art that arrives late waits for the next redraw instead of forcing one. */
    protected open val redrawOnArt = true

    protected fun art(uri: String?, fallback: Int = R.drawable.ic_car_movie): CarIcon =
        CarArt.icon(carContext, lifecycleScope, uri) { if (redrawOnArt) redrawSoon() }
            ?: CarArt.res(carContext, fallback)

    protected val apiLevel get() = carContext.carAppApiLevel

    protected fun gridLimit(): Int = runCatching {
        carContext.getCarService(ConstraintManager::class.java)
            .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_GRID)
    }.getOrDefault(6)

    protected fun listLimit(): Int = runCatching {
        carContext.getCarService(ConstraintManager::class.java)
            .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_LIST)
    }.getOrDefault(6)

    /** Opens a tile: a title's detail page, or the page behind a tile. */
    protected open fun open(tile: CarTile) {
        if (tile.id.startsWith("msg|")) return
        if (tile.playable && tile.id.startsWith("lp|")) {
            screenManager.push(DetailScreen(carContext, bridge, tile))
        } else {
            screenManager.push(ShelfScreen(carContext, bridge, tile))
        }
    }

    /** "65 min left", or the tile's own line. */
    protected fun subtitleOf(tile: CarTile): String? = tile.subtitle?.takeIf { it.isNotBlank() }

    protected fun gridItem(tile: CarTile): GridItem = GridItem.Builder()
        .setTitle(tile.title.ifBlank { " " })
        .apply { subtitleOf(tile)?.let { setText(it) } }
        .setImage(art(tile.art), GridItem.IMAGE_TYPE_LARGE)
        .setOnClickListener { open(tile) }
        .build()

    protected fun row(tile: CarTile): Row = Row.Builder()
        .setTitle(tile.title.ifBlank { " " })
        .apply { subtitleOf(tile)?.let { addText(it) } }
        .setImage(art(tile.art), Row.IMAGE_TYPE_LARGE)
        .apply { if (!tile.playable) setBrowsable(true) }
        .setOnClickListener { open(tile) }
        .build()

    /**
     * Big tiles, as Apple TV's rows. The hosts in cars so far draw no
     * sectioned grids inside tabs (Car API 8's SectionedItemTemplate crashed
     * the template host), so a page with one shelf is a grid of large tiles
     * and a page with several (letters, shelves) is a list with a section
     * each.
     */
    protected fun shelvesTemplate(
        shelves: List<CarShelf>,
        header: Header?,
        loading: Boolean,
        empty: String,
    ): Template {
        val nonEmpty = shelves.filter { it.tiles.isNotEmpty() }
        if (loading || nonEmpty.size <= 1) {
            return gridTemplate(nonEmpty.firstOrNull()?.tiles.orEmpty(), header, loading, empty)
        }
        val list = ListTemplate.Builder().apply { header?.let { setHeader(it) } }
        var budget = listLimit()
        for (shelf in nonEmpty) {
            if (budget <= 0) break
            val items = ItemList.Builder()
            shelf.tiles.take(budget).forEach { items.addItem(row(it)) }
            budget -= shelf.tiles.size
            list.addSectionedList(SectionedItemList.create(items.build(), shelf.title.ifBlank { " " }))
        }
        return list.build()
    }

    protected fun gridTemplate(
        tiles: List<CarTile>,
        header: Header?,
        loading: Boolean,
        empty: String,
    ): Template {
        val grid = GridTemplate.Builder().apply { header?.let { setHeader(it) } }
        if (loading) return grid.setLoading(true).build()
        val items = ItemList.Builder().setNoItemsMessage(empty)
        tiles.take(gridLimit()).forEach { items.addItem(gridItem(it)) }
        return grid
            .setSingleList(items.build())
            .apply { if (apiLevel >= 7) setItemSize(GridTemplate.ITEM_SIZE_LARGE) }
            .build()
    }

    /** Loads a page's art before it shows, so tiles don't pop in. */
    protected suspend fun preload(shelves: List<CarShelf>) =
        CarArt.preload(carContext, shelves.flatMap { s -> s.tiles.take(gridLimit()).map { it.art } })

    protected fun header(title: String, back: Boolean = true): Header = Header.Builder()
        .setTitle(title)
        .setStartHeaderAction(if (back) Action.BACK else Action.APP_ICON)
        .build()
}

/** A page behind a tile: Movies, a letter, a show's episodes. */
class ShelfScreen(carContext: CarContext, bridge: CarBridge, private val tile: CarTile) :
    RoxyScreen(carContext, bridge) {
    private var shelves: List<CarShelf>? = null

    init {
        lifecycleScope.launch {
            val page = parseShelves(bridge.map("children", mapOf("id" to tile.id)))
            preload(page)
            shelves = page
            invalidate()
        }
    }

    override fun onGetTemplate(): Template = shelvesTemplate(
        shelves.orEmpty(),
        header(tile.title),
        loading = shelves == null,
        empty = carContext.getString(R.string.car_empty),
    )
}
