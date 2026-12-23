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
import androidx.car.app.model.SectionedItemTemplate
import androidx.car.app.model.GridSection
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

    protected fun art(uri: String?, fallback: Int = R.drawable.ic_car_movie): CarIcon =
        CarArt.icon(carContext, lifecycleScope, uri) { redrawSoon() } ?: CarArt.res(carContext, fallback)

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
     * Shelves as Apple TV draws them: a titled row of big tiles each. Hosts
     * before Car API 8 get one grid when there's a single shelf, else a list
     * with a section per shelf.
     */
    protected fun shelvesTemplate(
        shelves: List<CarShelf>,
        header: Header?,
        loading: Boolean,
        empty: String,
    ): Template {
        if (loading) {
            return GridTemplate.Builder().setLoading(true).apply { header?.let { setHeader(it) } }.build()
        }
        val nonEmpty = shelves.filter { it.tiles.isNotEmpty() }
        if (apiLevel >= 8 && nonEmpty.isNotEmpty()) {
            runCatching { sectioned(nonEmpty, header) }.getOrNull()?.let { return it }
        }
        if (nonEmpty.size <= 1) {
            val items = ItemList.Builder().setNoItemsMessage(empty)
            nonEmpty.firstOrNull()?.tiles?.take(gridLimit())?.forEach { items.addItem(gridItem(it)) }
            return GridTemplate.Builder()
                .setSingleList(items.build())
                .apply {
                    if (apiLevel >= 7) setItemSize(GridTemplate.ITEM_SIZE_LARGE)
                    header?.let { setHeader(it) }
                }
                .build()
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

    private fun sectioned(shelves: List<CarShelf>, header: Header?): Template {
        val template = SectionedItemTemplate.Builder()
        header?.let { template.setHeader(it) }
        for (shelf in shelves) {
            val section = GridSection.Builder()
                .setItemSize(GridSection.ITEM_SIZE_LARGE)
                .setItems(shelf.tiles.take(gridLimit()).map { gridItem(it) })
            if (shelf.title.isNotBlank()) section.setTitle(shelf.title)
            template.addSection(section.build())
        }
        return template.build()
    }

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
            shelves = parseShelves(bridge.map("children", mapOf("id" to tile.id)))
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
