package org.moonfin.androidtv.car

import android.content.Intent
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator

/**
 * "Roxy TV" on the car's screen: browse like Apple TV, send a title to the
 * car player (the phone behind the rear screen), and a remote that shows
 * what the rear screen shows: artwork, the player bar and the synopsis.
 *
 * Music stays in the media browser (audio_service); this is a separate
 * templated app, so its screens aren't limited to an audio player's.
 */
class RoxyCarAppService : CarAppService() {
    // Sideloaded: Android Auto's developer mode, "Unknown sources", is what
    // lets it run at all, so any host may bind.
    override fun createHostValidator(): HostValidator = HostValidator.ALLOW_ALL_HOSTS_VALIDATOR

    @Suppress("OVERRIDE_DEPRECATION")
    override fun onCreateSession(): Session = RoxyCarSession()
}

class RoxyCarSession : Session() {
    override fun onCreateScreen(intent: Intent): Screen = HomeScreen(carContext, CarBridge(carContext))
}
