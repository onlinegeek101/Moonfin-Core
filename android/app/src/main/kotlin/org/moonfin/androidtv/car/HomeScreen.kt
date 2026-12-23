package org.moonfin.androidtv.car

import android.content.pm.PackageManager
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
    private var stable: Rect? = null
    /** The host's margin under the car's top bar, from the visible area. */
    private var topBar = 0f
    private var lastGood: Rect? = null
    private var drawQueued = false

    private val ui: RoxyUi = RoxyUi(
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

        // The stable area stays put while the action strip hides and shows,
        // so the layout doesn't jump under a finger.
        override fun onVisibleAreaChanged(visibleArea: Rect) {
            // With the button strip hidden the host insets the visible area
            // by the same margin on every side, below the car's top bar.
            val bar = (visibleArea.top - visibleArea.left).toFloat()
            if (bar > 0 && (topBar == 0f || bar < topBar)) topBar = bar
        }

        override fun onStableAreaChanged(stableArea: Rect) {
            stable = Rect(stableArea)
            requestDraw()
        }

        override fun onClick(x: Float, y: Float) = ui.click(x, y + tapOffset())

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
        // A keyboard or banner can squeeze the area for a moment: keep the
        // last full-size layout rather than shrink everything to a strip.
        val full = Rect(0, 0, holder.width, holder.height)
        val area = stable?.takeIf { it.height() >= holder.height / 2 } ?: lastGood ?: full
        lastGood = area
        try {
            ui.draw(canvas, area, full)
        } finally {
            target.unlockCanvasAndPost(canvas)
        }
    }

    /**
     * Cars with Android built in report taps relative to the app window,
     * below the car's top bar, while the surface spans the whole screen;
     * phones projecting to the car don't.
     */
    private fun tapOffset(): Float {
        if (!carContext.packageManager.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE)) return 0f
        return topBar
    }

    override fun onGetTemplate(): Template {
        val search = Action.Builder()
            .setIcon(CarIcon.Builder(IconCompat.createWithResource(carContext, R.drawable.ic_car_search)).build())
            .setOnClickListener { screenManager.push(SearchInputScreen(carContext) { ui.search(it) }) }
            .build()
        return NavigationTemplate.Builder()
            .setActionStrip(ActionStrip.Builder().addAction(search).build())
            // Without a map action strip the host sends no taps or swipes.
            .setMapActionStrip(ActionStrip.Builder().addAction(Action.PAN).build())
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
