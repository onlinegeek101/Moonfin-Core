// server-ui: wires Roxy's web build to a hosting Moonfin app (Roxy-lite).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:playback_core/playback_core.dart';

import '../../ui/navigation/home_refresh_bus.dart';
import 'roxy_host.dart';

bool _isAudio(dynamic item) {
  try {
    if ((item as dynamic).isAudioLike == true) return true;
  } catch (_) {}
  try {
    final type = (item as dynamic).type?.toString().toLowerCase() ?? '';
    return type.contains('audio') || type.contains('music');
  } catch (_) {
    return false;
  }
}

/// Call once after runApp. Does nothing outside web UI mode.
void installRoxyHost() {
  if (!roxyHostActive) return;
  PlaybackManager.handoff = (request) {
    if (request.items.any(_isAudio)) return false;
    roxyHostPost({
      'type': 'play',
      'itemIds': request.itemIds,
      'startIndex': request.startIndex,
      'startPositionTicks': request.startPosition.inMicroseconds * 10,
      if (request.mediaSourceId != null) 'mediaSourceId': request.mediaSourceId,
      if (request.audioStreamIndex != null)
        'audioStreamIndex': request.audioStreamIndex,
      if (request.subtitleStreamIndex != null)
        'subtitleStreamIndex': request.subtitleStreamIndex,
    });
    return true;
  };
  // The app asks the page first and the page always takes Back. It runs
  // exactly what the system Back button runs natively (the engine's
  // popRoute message, so the app's own back chain decides: close a sheet,
  // pop, leave a page opened directly for Home, or ask to exit on Home).
  // When nothing takes it, the hosting app closes, as native does.
  roxyHostOnBack(() {
    ServicesBinding.instance.channelBuffers.push(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        const MethodCall('popRoute'),
      ),
      (reply) {
        var handled = true;
        try {
          if (reply != null) {
            handled = SystemChannels.navigation.codec
                    .decodeEnvelope(reply) !=
                false;
          }
        } catch (_) {}
        if (!handled) roxyHostPost({'type': 'exit'});
      },
    );
    return true;
  });
  // Watched progress changed in the app's player: home re-reads it, the
  // way it does when the in-page player closes.
  roxyHostOnEvent((event) {
    final type = event['type'];
    if (type == 'playbackEnded' || type == 'resumed') {
      homeRefreshBus.requestNowOrAfterNavigation();
    }
  });
  WidgetsBinding.instance.addPostFrameCallback((_) {
    roxyHostPost({'type': 'ready'});
  });
}
