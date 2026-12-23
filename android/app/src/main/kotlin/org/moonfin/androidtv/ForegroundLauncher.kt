package org.moonfin.androidtv

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Brings Roxy to the front when the car player is sent something while it's
 * in the background: the video only starts, and only reaches the rear screen,
 * with the app on screen. Android lets a background app open its activity
 * only with "Display over other apps", which the car player's settings ask
 * for.
 *
 * Holds only the application context, so the handler can stay on the engine
 * after the activity goes.
 */
class ForegroundLauncher(private val context: Context) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canOpenFromBackground" -> result.success(canOpen())
            "requestOpenFromBackground" -> result.success(requestPermission())
            "bringToFront" -> result.success(bringToFront())
            "keepAlive" -> {
                if (call.argument<Boolean>("on") == true) {
                    result.success(CarPlayerService.start(context))
                } else {
                    CarPlayerService.stop(context)
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun canOpen(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || Settings.canDrawOverlays(context)

    private fun requestPermission(): Boolean = runCatching {
        context.startActivity(
            Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        true
    }.getOrDefault(false)

    private fun bringToFront(): Boolean {
        if (!canOpen()) return false
        return runCatching {
            context.startActivity(
                Intent(context, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                ),
            )
            true
        }.getOrDefault(false)
    }

    companion object {
        const val CHANNEL = "roxy/foreground"
    }
}
