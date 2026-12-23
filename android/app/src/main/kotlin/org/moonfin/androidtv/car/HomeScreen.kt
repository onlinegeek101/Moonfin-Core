package org.moonfin.androidtv.car

import androidx.car.app.CarContext
import androidx.car.app.model.Action
import androidx.car.app.model.CarIcon
import androidx.car.app.model.ItemList
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Tab
import androidx.car.app.model.TabContents
import androidx.car.app.model.TabTemplate
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.moonfin.androidtv.R

/**
 * The app's root: Watch (Apple TV-style shelves), Search, and Now Playing,
 * the remote for the car player.
 */
class HomeScreen(carContext: CarContext, bridge: CarBridge) : RoxyScreen(carContext, bridge) {
    private var tab = TAB_WATCH
    private var player: String? = null
    private var shelves: List<CarShelf>? = null
    private var results: List<CarShelf>? = null
    private var searching = false
    private var lastQuery = ""
    private var now: Map<String, Any?>? = null
    private var nowLoaded = false
    private var poll: Job? = null

    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                reloadHome()
                if (tab == TAB_REMOTE) startPolling()
            }

            override fun onStop(owner: LifecycleOwner) {
                poll?.cancel()
            }
        })
    }

    private fun reloadHome() {
        lifecycleScope.launch {
            val page = bridge.map("home")
            player = page?.get("player") as? String
            shelves = parseShelves(page)
            invalidate()
        }
    }

    /** Opens Now Playing, as after "Play on Sienna". */
    fun showRemote() {
        tab = TAB_REMOTE
        nowLoaded = false
        startPolling()
        invalidate()
    }

    private fun startPolling() {
        poll?.cancel()
        poll = lifecycleScope.launch {
            while (true) {
                val fresh = bridge.map("nowPlaying")
                if (fresh != now || !nowLoaded) {
                    now = fresh
                    nowLoaded = true
                    player = fresh?.get("player") as? String ?: player
                    invalidate()
                }
                delay(POLL_MS)
            }
        }
    }

    private fun icon(res: Int): CarIcon = CarIcon.Builder(IconCompat.createWithResource(carContext, res)).build()

    override fun onGetTemplate(): Template {
        val contents = when (tab) {
            TAB_SEARCH -> searchTemplate()
            TAB_REMOTE -> remoteTemplate()
            else -> watchTemplate()
        }
        return TabTemplate.Builder(object : TabTemplate.TabCallback {
            override fun onTabSelected(tabContentId: String) {
                tab = tabContentId
                if (tab == TAB_REMOTE) startPolling() else poll?.cancel()
                invalidate()
            }
        })
            .setHeaderAction(Action.APP_ICON)
            .addTab(tab(TAB_WATCH, R.string.car_tab_watch, R.drawable.ic_car_library))
            .addTab(tab(TAB_SEARCH, R.string.car_tab_search, R.drawable.ic_car_search))
            .addTab(tab(TAB_REMOTE, R.string.car_tab_remote, R.drawable.ic_car_remote))
            .setTabContents(TabContents.Builder(contents).build())
            .setActiveTabContentId(tab)
            .build()
    }

    private fun tab(id: String, title: Int, icon: Int) = Tab.Builder()
        .setContentId(id)
        .setTitle(carContext.getString(title))
        .setIcon(icon(icon))
        .build()

    private fun watchTemplate(): Template {
        val list = shelves
        if (list != null && list.all { it.tiles.isEmpty() } && player == null) {
            return MessageTemplate.Builder(carContext.getString(R.string.car_no_player)).build()
        }
        return shelvesTemplate(
            list.orEmpty(),
            header = null,
            loading = list == null,
            empty = carContext.getString(R.string.car_empty),
        )
    }

    private fun searchTemplate(): Template {
        val items = ItemList.Builder().setNoItemsMessage(carContext.getString(R.string.car_no_results))
        results?.flatMap { it.tiles }?.take(listLimit())?.forEach { items.addItem(row(it)) }
        return SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
            override fun onSearchSubmitted(searchText: String) = search(searchText)
            override fun onSearchTextChanged(searchText: String) {
                if (searchText.length >= 3) search(searchText)
            }
        })
            .setSearchHint(carContext.getString(R.string.car_search_hint))
            .setInitialSearchText(lastQuery)
            .setShowKeyboardByDefault(false)
            .setLoading(searching)
            .apply { if (!searching) setItemList(items.build()) }
            .build()
    }

    private fun search(query: String) {
        lastQuery = query
        searching = true
        invalidate()
        lifecycleScope.launch {
            val page = bridge.map("search", mapOf("query" to query))
            if (query != lastQuery) return@launch
            results = parseShelves(page)
            searching = false
            invalidate()
        }
    }

    private fun remoteTemplate(): Template {
        if (!nowLoaded) return PaneTemplate.Builder(Pane.Builder().setLoading(true).build()).build()
        val info = now
        val name = info?.get("player") as? String ?: player ?: ""
        if (info?.get("playing") != true) {
            return MessageTemplate.Builder(carContext.getString(R.string.car_nothing_playing, name))
                .setIcon(icon(R.drawable.ic_car_remote))
                .addAction(
                    Action.Builder()
                        .setTitle(carContext.getString(R.string.car_browse))
                        .setOnClickListener {
                            tab = TAB_WATCH
                            poll?.cancel()
                            invalidate()
                        }
                        .build(),
                )
                .build()
        }
        val paused = info["paused"] == true
        val positionMs = (info["positionMs"] as? Number)?.toLong() ?: 0L
        val durationMs = (info["durationMs"] as? Number)?.toLong()
        val hero = (info["hero"] as? String)?.let { CarArt.bitmap(carContext, lifecycleScope, it) { redrawSoon() } }
        val card = RemoteCard.render(hero, positionMs, durationMs, paused)

        val title = info["title"] as? String ?: ""
        val episode = info["episode"] as? String
        val meta = info["meta"] as? String
        val overview = info["overview"] as? String
        val status = listOfNotNull(
            carContext.getString(if (paused) R.string.car_paused else R.string.car_playing),
            durationMs?.let { "${RemoteCard.clock(positionMs)} / ${RemoteCard.clock(it)}" },
            info["label"] as? String,
        ).joinToString(" · ")

        val pane = Pane.Builder()
            .setImage(CarIcon.Builder(IconCompat.createWithBitmap(card)).build())
            .addRow(
                Row.Builder()
                    .setTitle(title.ifBlank { " " })
                    .addText(listOfNotNull(episode, status).joinToString(" · "))
                    .build(),
            )
        if (!meta.isNullOrBlank()) pane.addRow(Row.Builder().setTitle(meta).build())
        if (!overview.isNullOrBlank()) pane.addRow(Row.Builder().setTitle(overview).build())
        pane.addAction(
            Action.Builder()
                .setTitle(carContext.getString(if (paused) R.string.car_play else R.string.car_pause))
                .setIcon(icon(if (paused) R.drawable.ic_car_play else R.drawable.ic_car_pause))
                .setFlags(Action.FLAG_PRIMARY)
                .setOnClickListener { control("play_pause") }
                .build(),
        )
        pane.addAction(
            Action.Builder()
                .setTitle(carContext.getString(R.string.car_controls))
                .setOnClickListener { screenManager.push(ControlsScreen(carContext, bridge, this)) }
                .build(),
        )
        return PaneTemplate.Builder(pane.build()).build()
    }

    fun control(command: String) {
        lifecycleScope.launch {
            bridge.call("control", mapOf("command" to command))
            delay(600)
            now = bridge.map("nowPlaying")
            invalidate()
        }
    }

    fun isPaused(): Boolean = now?.get("paused") == true

    companion object {
        const val TAB_WATCH = "watch"
        const val TAB_SEARCH = "search"
        const val TAB_REMOTE = "remote"
        private const val POLL_MS = 5_000L
    }
}
