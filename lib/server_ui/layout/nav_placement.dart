// server-ui: where the manifest puts the navigation, per form factor.
//
//   "topBar": {
//     "placement": {"mobile": "bottom"},   // or one value for every device
//     "maxTabs": 5
//   }
//
// `placement` is "top", "bottom" or "left", either one value or a map keyed by
// form factor ("tv", "mobile", "desktop"). A form factor it doesn't name, or
// a value that device can't show (a bottom bar off a phone), keeps the user's
// own navbar setting. While it applies it stands in for that setting, which
// is left as the user saved it. Absent: stock.
//
// The phone's bottom bar takes `topBar.bar.background`, laid on the page
// background so it stays solid enough to read over posters.
//
// `maxTabs` (1 to 6) is how many manifest entries the phone's bottom bar
// holds before the "You" cell; stock holds 4.

import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart';
import 'package:moonfin_design/moonfin_design.dart' show tryParseThemeColor;

import '../../preference/preference_constants.dart';
import '../../preview/preview_mode.dart';
import '../../util/platform_detection.dart';
import '../theme/server_ui_style.dart';

/// The navbar position the manifest sets for this device, or null.
NavbarPosition? serverUiNavbarPosition() {
  final raw = ServerUiStyle.active.value.components['topBar']?['placement'];
  final value = raw is Map ? raw[PlatformDetection.formFactor] : raw;
  return switch (value) {
    'top' => NavbarPosition.top,
    'left' => NavbarPosition.left,
    // The same rule as the navbar settings: a bottom bar is a phone's.
    'bottom'
        when PlatformDetection.useMobileUi && (!kIsWeb || PreviewMode.active) =>
      NavbarPosition.bottom,
    _ => null,
  };
}

/// How many manifest entries the bottom bar holds, or [stock].
int serverUiBottomBarTabs(int stock) {
  final raw = ServerUiStyle.active.value.components['topBar']?['maxTabs'];
  return raw is num ? raw.toInt().clamp(1, 6) : stock;
}

/// The bottom bar's fill: `topBar.bar.background` on [page], or [stock].
Color serverUiBottomBarSurface(Color stock, Color page) {
  final bar = ServerUiStyle.active.value.components['topBar']?['bar'];
  final raw = bar is Map ? bar['background'] : null;
  final color = raw is String ? tryParseThemeColor(raw) : null;
  return color == null ? stock : Color.alphaBlend(color, page);
}
