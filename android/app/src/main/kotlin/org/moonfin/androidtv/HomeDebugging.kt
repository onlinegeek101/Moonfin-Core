package org.moonfin.androidtv

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.provider.Settings
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.net.Inet4Address
import java.util.concurrent.TimeUnit

/**
 * Lets the home server install Roxy updates with no one at the phone: on the
 * home Wi-Fi, Roxy turns Wireless debugging on so the already-paired server
 * can reach it. (An in-app self-update would make Roxy its own installer of
 * record, and Android Auto then hides the car app.)
 *
 * Off unless the server set it up over adb: it needs WRITE_SECURE_SETTINGS
 * granted, and the home network in the global setting `roxy_adb_home` as a
 * CIDR block (`192.168.1.0/24`). Anywhere else it does nothing; pairing
 * still limits who can connect.
 */
object HomeDebugging {
    private const val TAG = "HomeDebugging"
    private const val HOME_KEY = "roxy_adb_home"
    private const val ADB_WIFI = "adb_wifi_enabled"
    private const val WORK = "roxy-home-debugging"

    @Volatile private var watching = false

    fun start(context: Context) {
        if (!allowed(context)) return
        val app = context.applicationContext
        // Wi-Fi joins while the process is up; once per process.
        if (!watching) runCatching {
            watching = true
            app.getSystemService(ConnectivityManager::class.java).registerNetworkCallback(
                android.net.NetworkRequest.Builder()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .build(),
                object : ConnectivityManager.NetworkCallback() {
                    override fun onLinkPropertiesChanged(network: Network, lp: LinkProperties) {
                        check(app)
                    }
                },
            )
        }
        // And a periodic check on Wi-Fi for when it isn't.
        runCatching {
            WorkManager.getInstance(app).enqueueUniquePeriodicWork(
                WORK,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<Check>(15, TimeUnit.MINUTES)
                    .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.UNMETERED).build())
                    .build(),
            )
        }
        check(app)
    }

    private fun allowed(context: Context) =
        context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED &&
            !Settings.Global.getString(context.contentResolver, HOME_KEY).isNullOrBlank()

    fun check(context: Context) {
        if (!allowed(context)) return
        val home = Settings.Global.getString(context.contentResolver, HOME_KEY) ?: return
        if (!onHomeWifi(context, home)) return
        runCatching {
            if (Settings.Global.getInt(context.contentResolver, ADB_WIFI, 0) != 1) {
                Settings.Global.putInt(context.contentResolver, ADB_WIFI, 1)
                Log.i(TAG, "Wireless debugging on for the home network")
            }
        }.onFailure { Log.w(TAG, "Couldn't turn on Wireless debugging: $it") }
    }

    private fun onHomeWifi(context: Context, cidr: String): Boolean {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        // Every network, not just the default: with a VPN up (Tailscale) the
        // default is the VPN, and the Wi-Fi underneath is the one that counts.
        @Suppress("DEPRECATION")
        return cm.allNetworks.any { network ->
            val caps = cm.getNetworkCapabilities(network)
            val lp = cm.getLinkProperties(network)
            caps != null && lp != null &&
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                lp.linkAddresses.any { la ->
                    val a = la.address
                    a is Inet4Address && inBlock(a.address, cidr)
                }
        }
    }

    internal fun inBlock(ip: ByteArray, cidr: String): Boolean {
        val parts = cidr.trim().split("/")
        val base = parts[0].split(".").mapNotNull { it.toIntOrNull() }
        val bits = parts.getOrNull(1)?.toIntOrNull() ?: 32
        if (base.size != 4 || ip.size != 4 || bits !in 0..32) return false
        fun toInt(b: List<Int>) = b.fold(0L) { acc, x -> (acc shl 8) or (x.toLong() and 0xFF) }
        val mask = if (bits == 0) 0L else (0xFFFFFFFFL shl (32 - bits)) and 0xFFFFFFFFL
        return (toInt(ip.map { it.toInt() and 0xFF }) and mask) == (toInt(base) and mask)
    }

    class Check(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
        override suspend fun doWork(): Result {
            check(applicationContext)
            return Result.success()
        }
    }
}

/** Starts [HomeDebugging] after a reboot or an update, before Roxy is opened. */
class HomeDebuggingReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        HomeDebugging.start(context)
    }
}
