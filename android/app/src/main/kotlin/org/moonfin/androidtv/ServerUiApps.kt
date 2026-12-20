package org.moonfin.androidtv

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * server-ui: installed-app checks and explicit launches for manifest actions
 * (lib/server_ui/actions/server_ui_apps.dart). Only packages the manifest
 * names are asked about; Android 11+ needs them visible through the
 * `<queries>` block in AndroidManifest.xml.
 */
class ServerUiApps(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "roxy/apps"
    }

    private val packageManager = context.packageManager

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installed" -> {
                val packages = call.arguments as? List<*> ?: emptyList<Any>()
                result.success(packages.filterIsInstance<String>().filter(::isInstalled))
            }
            "launch" -> {
                val args = call.arguments as? Map<*, *>
                val intent = args?.let(::buildIntent)
                if (intent == null) {
                    result.success(false)
                    return
                }
                try {
                    context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                } catch (e: ActivityNotFoundException) {
                    result.success(false)
                } catch (e: SecurityException) {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun isInstalled(pkg: String): Boolean = try {
        packageManager.getPackageInfo(pkg, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /** The intent the manifest described, or null when nothing handles it. */
    private fun buildIntent(args: Map<*, *>): Intent? {
        val pkg = args["package"] as? String
        val data = args["data"] as? String
        val mime = args["mimeType"] as? String
        // A package with nothing to open: its launcher entry.
        if (data == null && mime == null && pkg != null) {
            return packageManager.getLeanbackLaunchIntentForPackage(pkg)
                ?: packageManager.getLaunchIntentForPackage(pkg)
        }
        val intent = Intent(args["action"] as? String ?: Intent.ACTION_VIEW)
        val uri = data?.let(Uri::parse)
        when {
            uri != null && mime != null -> intent.setDataAndType(uri, mime)
            uri != null -> intent.data = uri
            mime != null -> intent.type = mime
        }
        if (pkg != null) intent.setPackage(pkg)
        (args["categories"] as? List<*>)?.filterIsInstance<String>()?.forEach(intent::addCategory)
        (args["extras"] as? Map<*, *>)?.forEach { (k, v) ->
            val key = k as? String ?: return@forEach
            when (v) {
                is String -> intent.putExtra(key, v)
                is Boolean -> intent.putExtra(key, v)
                is Int -> intent.putExtra(key, v)
                is Long -> intent.putExtra(key, v)
                is Double -> intent.putExtra(key, v)
            }
        }
        return if (intent.resolveActivity(packageManager) != null) intent else null
    }
}
