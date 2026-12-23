package org.moonfin.androidtv.car

import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.model.Action
import androidx.car.app.model.CarIcon
import androidx.car.app.model.GridItem
import androidx.car.app.model.GridTemplate
import androidx.car.app.model.ItemList
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import org.moonfin.androidtv.R

/**
 * One title, as Apple TV's detail page: the backdrop, a meta line
 * ("★ 7.4 · 2004 · Comedy · PG · 1h 52m"), the synopsis, and one big
 * "Play on Sienna".
 */
class DetailScreen(carContext: CarContext, bridge: CarBridge, private val tile: CarTile) :
    RoxyScreen(carContext, bridge) {
    private var detail: Map<String, Any?>? = null
    private var loaded = false
    private var sending = false

    init {
        lifecycleScope.launch {
            val info = bridge.map("detail", mapOf("id" to tile.id))
            CarArt.preload(carContext, listOf(info?.get("hero") as? String), timeoutMs = 1_500)
            detail = info
            loaded = true
            invalidate()
        }
    }

    private val player get() = detail?.get("player") as? String ?: bridge.playerName ?: ""

    override fun onGetTemplate(): Template {
        val header = header(detail?.get("title") as? String ?: tile.title)
        // The tile's own art and title show at once, and Play works before
        // the rest arrives.
        if (sending) {
            return PaneTemplate.Builder(Pane.Builder().setLoading(true).build()).setHeader(header).build()
        }
        val info = detail
        val pane = Pane.Builder()
        val hero = info?.get("hero") as? String ?: tile.art
        pane.setImage(art(hero))
        val episode = info?.get("episode") as? String
        val meta = info?.get("meta") as? String
        val overview = info?.get("overview") as? String
        val top = listOfNotNull(episode, meta).filter { it.isNotBlank() }
        if (top.isNotEmpty()) {
            pane.addRow(Row.Builder().setTitle(top.first()).apply { top.drop(1).forEach { addText(it) } }.build())
        }
        if (!overview.isNullOrBlank()) pane.addRow(Row.Builder().setTitle(overview).build())
        if (top.isEmpty() && overview.isNullOrBlank()) pane.addRow(Row.Builder().setTitle(tile.title).build())

        val resumeMs = (info?.get("resumeMs") as? Number)?.toLong()
        pane.addAction(
            Action.Builder()
                .setTitle(
                    carContext.getString(
                        if (resumeMs != null) R.string.car_resume_on else R.string.car_play_on,
                        player,
                    ),
                )
                .setIcon(CarIcon.Builder(IconCompat.createWithResource(carContext, R.drawable.ic_car_play)).build())
                .setFlags(Action.FLAG_PRIMARY)
                .setOnClickListener { play(resumeMs ?: 0L) }
                .build(),
        )
        if (resumeMs != null) {
            pane.addAction(
                Action.Builder()
                    .setTitle(carContext.getString(R.string.car_from_start))
                    .setOnClickListener { play(0L) }
                    .build(),
            )
        }
        return PaneTemplate.Builder(pane.build()).setHeader(header).build()
    }

    private fun play(startMs: Long) {
        sending = true
        invalidate()
        CarToast.makeText(carContext, carContext.getString(R.string.car_sending, player), CarToast.LENGTH_LONG).show()
        lifecycleScope.launch {
            val ok = bridge.call("play", mapOf("id" to tile.id, "startMs" to startMs)) == true
            sending = false
            if (ok) {
                val info = detail.orEmpty()
                screenManager.popToRoot()
                (screenManager.top as? HomeScreen)?.showRemote(
                    mapOf(
                        "player" to player,
                        "playing" to true,
                        "id" to tile.id,
                        "title" to (info["title"] ?: tile.title),
                        "episode" to info["episode"],
                        "meta" to info["meta"],
                        "overview" to info["overview"],
                        "hero" to info["hero"],
                        "positionMs" to startMs,
                        "durationMs" to info["durationMs"],
                        "paused" to false,
                        "label" to carContext.getString(R.string.car_on, player),
                    ),
                )
            } else {
                CarToast.makeText(carContext, carContext.getString(R.string.car_unreachable, player), CarToast.LENGTH_LONG).show()
                invalidate()
            }
        }
    }
}

/** Big buttons for the car player: back 10, play/pause, forward 30, stop. */
class ControlsScreen(carContext: CarContext, bridge: CarBridge, private val home: HomeScreen) :
    RoxyScreen(carContext, bridge) {
    override fun onGetTemplate(): Template {
        val paused = home.isPaused()
        fun button(label: Int, icon: Int, command: String) = GridItem.Builder()
            .setTitle(carContext.getString(label))
            .setImage(CarIcon.Builder(IconCompat.createWithResource(carContext, icon)).build(), GridItem.IMAGE_TYPE_ICON)
            .setOnClickListener {
                home.control(command)
                if (command == "stop") screenManager.pop() else invalidate()
            }
            .build()
        val items = ItemList.Builder()
            .addItem(button(R.string.car_back10, R.drawable.ic_car_replay10, "back10"))
            .addItem(
                button(
                    if (paused) R.string.car_play else R.string.car_pause,
                    if (paused) R.drawable.ic_car_play else R.drawable.ic_car_pause,
                    "play_pause",
                ),
            )
            .addItem(button(R.string.car_forward30, R.drawable.ic_car_forward30, "forward30"))
            .addItem(button(R.string.car_stop, R.drawable.ic_car_stop, "stop"))
            .build()
        return GridTemplate.Builder()
            .setSingleList(items)
            .setHeader(header(carContext.getString(R.string.car_controls)))
            .apply { if (apiLevel >= 7) setItemSize(GridTemplate.ITEM_SIZE_LARGE) }
            .build()
    }
}
