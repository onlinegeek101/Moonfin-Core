package org.moonfin.androidtv.car

import android.content.Context
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Asks the app's Dart side (CarRemoteBridge in lib/playback/car_remote_bridge.dart)
 * for what to draw. The engine is audio_service's, shared with the phone UI
 * and the media browser; when the app isn't running it's started here, as
 * Android Auto's media browser would.
 */
class CarBridge(private val context: Context) {
    private object NotReady

    private suspend fun engine(): FlutterEngine = withContext(Dispatchers.Main) {
        FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId())
            ?: AudioServicePlugin.getFlutterEngine(context.applicationContext)
    }

    /** The result, or null when Dart fails or doesn't answer in time. */
    suspend fun call(method: String, args: Map<String, Any?> = emptyMap()): Any? {
        // Right after a cold start Dart hasn't bound the channel yet.
        repeat(40) {
            val result = withTimeoutOrNull(CALL_TIMEOUT_MS) { once(method, args) }
            if (result !== NotReady) return result
            delay(250)
        }
        return null
    }

    private suspend fun once(method: String, args: Map<String, Any?>): Any? {
        val done = CompletableDeferred<Any?>()
        withContext(Dispatchers.Main) {
            MethodChannel(engine().dartExecutor.binaryMessenger, CHANNEL).invokeMethod(
                method,
                args,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        done.complete(result)
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        done.complete(null)
                    }

                    override fun notImplemented() {
                        done.complete(NotReady)
                    }
                },
            )
        }
        return done.await()
    }

    @Suppress("UNCHECKED_CAST")
    suspend fun map(method: String, args: Map<String, Any?> = emptyMap()): Map<String, Any?>? =
        (call(method, args) as? Map<String, Any?>)?.also { page ->
            (page["player"] as? String)?.let { playerName = it }
        }

    /** The car player's name ("Sienna"), from the last page that named it. */
    var playerName: String? = null
        private set

    companion object {
        const val CHANNEL = "roxy/car_remote"
        private const val CALL_TIMEOUT_MS = 45_000L
    }
}

/** A tile on a shelf, as CarRemoteBridge sends it. */
data class CarTile(
    val id: String,
    val title: String,
    val subtitle: String?,
    val art: String?,
    val backdrop: String?,
    val logo: String?,
    val poster: String?,
    val meta: String?,
    val progress: Double?,
    val onPlayer: Boolean,
    val playable: Boolean,
    /** Music: square art, title and artist under it. */
    val square: Boolean = false,
) {
    /** A whole-library page (lpcat|…), drawn as a big category tile. */
    val isCategory get() = id.startsWith("lpcat|") && id.split("|").size == 3

    /** A letter jump (lpcat|…|A). */
    val isLetter get() = id.startsWith("lpcat|") && id.split("|").size > 3

    val isSeries get() = id.startsWith("lpseries|")
}

data class CarShelf(val title: String, val tiles: List<CarTile>)

@Suppress("UNCHECKED_CAST")
fun parseShelves(page: Map<String, Any?>?): List<CarShelf> =
    (page?.get("shelves") as? List<Map<String, Any?>>).orEmpty().map { shelf ->
        CarShelf(
            title = shelf["title"] as? String ?: "",
            tiles = (shelf["items"] as? List<Map<String, Any?>>).orEmpty().map {
                CarTile(
                    id = it["id"] as String,
                    title = it["title"] as? String ?: "",
                    subtitle = it["subtitle"] as? String,
                    art = it["art"] as? String,
                    backdrop = it["backdrop"] as? String,
                    logo = it["logo"] as? String,
                    poster = it["poster"] as? String,
                    meta = it["meta"] as? String,
                    progress = (it["progress"] as? Number)?.toDouble(),
                    onPlayer = it["onPlayer"] as? Boolean ?: false,
                    playable = it["playable"] as? Boolean ?: false,
                    square = it["square"] as? Boolean ?: false,
                )
            },
        )
    }
