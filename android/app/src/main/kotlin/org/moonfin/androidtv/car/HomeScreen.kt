package org.moonfin.androidtv.car

import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import androidx.activity.OnBackPressedCallback
import androidx.car.app.AppManager
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.model.ItemList
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import org.moonfin.androidtv.R

/**
 * The car app's one screen: Roxy draws everything itself on the car's
 * surface (RoxyUi), since the stock templates can't show artwork like
 * this. The surface comes with the navigation template, which is why the
 * app is declared as one; it never starts navigation. Typing a search goes
 * through the car's own search screen and keyboard.
 */
class HomeScreen(carContext: CarContext, bridge: CarBridge) : Screen(carContext) {
    private val main = Handler(Looper.getMainLooper())
    private var container: SurfaceContainer? = null
    private var visible: Rect? = null
    private var drawQueued = false

    private val ui = RoxyUi(
        carContext,
        bridge,
        lifecycleScope,
        redraw = ::requestDraw,
        askForSearch = { screenManager.push(SearchInputScreen(carContext) { ui.search(it) }) },
    )

    private val surface = object : SurfaceCallback {
        override fun onSurfaceAvailable(surfaceContainer: SurfaceContainer) {
            container = surfaceContainer
            requestDraw()
        }

        override fun onSurfaceDestroyed(surfaceContainer: SurfaceContainer) {
            container = null
        }

        override fun onVisibleAreaChanged(visibleArea: Rect) {
            visible = Rect(visibleArea)
            requestDraw()
        }

        override fun onStableAreaChanged(stableArea: Rect) {
            if (visible == null) visible = Rect(stableArea)
            requestDraw()
        }

        override fun onClick(x: Float, y: Float) = ui.click(x, y)

        override fun onScroll(distanceX: Float, distanceY: Float) = ui.scroll(distanceX, distanceY)
    }

    private val tick = object : Runnable {
        override fun run() {
            if (ui.showsRemote) {
                tickCount++
                // The clock moves every second; the server is asked every few.
                if (tickCount % POLL_EVERY == 0) ui.poll()
                if (ui.clockRunning) requestDraw()
            }
            main.postDelayed(this, 1_000)
        }
    }
    private var tickCount = 0

    init {
        carContext.getCarService(AppManager::class.java).setSurfaceCallback(surface)
        carContext.onBackPressedDispatcher.addCallback(
            this,
            object : OnBackPressedCallback(true) {
                override fun handleOnBackPressed() {
                    if (!ui.back()) screenManager.pop()
                }
            },
        )
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                ui.load()
                main.post(tick)
            }

            override fun onStop(owner: LifecycleOwner) {
                main.removeCallbacks(tick)
            }
        })
    }

    private fun requestDraw() {
        if (drawQueued) return
        drawQueued = true
        main.post {
            drawQueued = false
            draw()
        }
    }

    private fun draw() {
        val holder = container ?: return
        val target = holder.surface ?: return
        if (!target.isValid) return
        val canvas = runCatching { target.lockHardwareCanvas() }.getOrNull()
            ?: runCatching { target.lockCanvas(null) }.getOrNull()
            ?: return
        try {
            ui.draw(canvas, visible ?: Rect(0, 0, holder.width, holder.height))
        } finally {
            target.unlockCanvasAndPost(canvas)
        }
    }

    override fun onGetTemplate(): Template {
        val search = Action.Builder()
            .setIcon(CarIcon.Builder(IconCompat.createWithResource(carContext, R.drawable.ic_car_search)).build())
            .setOnClickListener { screenManager.push(SearchInputScreen(carContext) { ui.search(it) }) }
            .build()
        return NavigationTemplate.Builder()
            .setActionStrip(ActionStrip.Builder().addAction(search).build())
            .setBackgroundColor(CarColor.createCustom(RoxyPaint.INK, RoxyPaint.INK))
            .build()
    }

    companion object {
        private const val POLL_EVERY = 3
    }
}

/** The car's own search screen, for typing or speaking a title. */
class SearchInputScreen(carContext: CarContext, private val onQuery: (String) -> Unit) : Screen(carContext) {
    override fun onGetTemplate(): Template = SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
        override fun onSearchSubmitted(searchText: String) {
            onQuery(searchText)
            screenManager.pop()
        }

        override fun onSearchTextChanged(searchText: String) = Unit
    })
        .setHeaderAction(Action.BACK)
        .setSearchHint(carContext.getString(R.string.car_search_hint))
        .setShowKeyboardByDefault(true)
        .setItemList(ItemList.Builder().build())
        .build()
}
