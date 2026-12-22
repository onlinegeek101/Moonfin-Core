// server-ui: Roxy ships its defaults preset instead of asking for them.
//
// Moonfin's first-run setup wizard never runs (a deliberate re-run from
// Settings still does). Every setting it would have asked keeps the app's
// per-device default until the user changes it, and a theme can supply other
// defaults, as plain values, one for every device or a map by form factor
// ("tv", "mobile", "desktop"):
//
//   "components": {
//     "defaults": {
//       "homeRows": {"tv": "carousel", "mobile": "v1"},   // v1, v2, carousel
//       "detailStyle": "frost",          // classic, modern, spotlight, frost...
//       "mediaBar": "gallery",           // moonfin, gallery, banner, off...
//       "topBarStyle": "classic",        // classic, tabline, atlas...
//       "bottomBarStyle": "dock",        // dock, split, strip...
//       "sidebarStyle": "classic",
//       "screensaver": "clock",          // none, moonfinLogo, clock, runner
//       "screensaverMovement": "staticCorner"  // staticCorner, slow, ...
//     }
//   }
//
// They stand in only while the user hasn't stored the setting; the user's
// own choice always wins. Where the navigation goes is `topBar.placement`.
// An unknown name keeps the app's default.

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:jellyfin_preference/jellyfin_preference.dart';

import '../../util/platform_detection.dart';
import '../theme/server_ui_style.dart';

/// The theme's name for each setting it may default, by preference key.
const _names = {
  'pref_home_rows_style': 'homeRows',
  'pref_detail_screen_style': 'detailStyle',
  'mediaBarMode': 'mediaBar',
  'pref_top_navbar_style': 'topBarStyle',
  'pref_bottom_navbar_style': 'bottomBarStyle',
  'pref_sidebar_style': 'sidebarStyle',
  'pref_screensaver_component': 'screensaver', // none, moonfinLogo, clock...
  'pref_screensaver_movement': 'screensaverMovement', // staticCorner, slow...
};

/// Whether Moonfin's first-run setup wizard is skipped: always in Roxy.
bool serverUiSkipsSetupWizard() => debugServerUiSkipsSetupWizard;

/// Tests of the stock wizard turn the skip off.
@visibleForTesting
bool debugServerUiSkipsSetupWizard = true;

/// The theme's default for [pref] on this device, or null for the app's own.
Object? serverUiPreferenceDefault(Preference<Object?> pref) {
  final name = _names[pref.key];
  if (name == null) return null;
  final block = ServerUiStyle.active.value.components['defaults'];
  if (block == null) return null;
  final raw = block[name];
  final value = raw is Map ? raw[PlatformDetection.formFactor] : raw;
  if (value is! String || value.isEmpty) return null;
  if (pref is EnumPreference) {
    for (final v in pref.values) {
      if (v.name == value) return v;
    }
    return null;
  }
  return pref.defaultValue is String ? value : null;
}
