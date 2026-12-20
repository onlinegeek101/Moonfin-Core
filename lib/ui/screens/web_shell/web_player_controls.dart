import 'dart:async';

import 'package:flutter/foundation.dart';

/// Lets a web page draw the player's controls while the native player keeps
/// doing everything else: decoding, the picture, audio, tracks, subtitles,
/// progress reports and next-up.
///
/// While [active] is true the native player screen keeps its own controls
/// hidden, and a transparent web overlay on top of it shows the page's
/// controls instead. Turning it off (the page asks for the native controls,
/// or the overlay goes away) hands the controls back.
class WebPlayerControls {
  WebPlayerControls._();

  static final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  static final StreamController<void> _exit =
      StreamController<void>.broadcast();

  /// Asks the player screen to close the way its own Back would: stop,
  /// report progress and pop.
  static Stream<void> get exitRequests => _exit.stream;

  static void requestExit() => _exit.add(null);
}
