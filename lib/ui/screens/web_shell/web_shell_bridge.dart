import 'dart:convert';

/// The contract between the app and a web UI it hosts in web UI mode.
///
/// Web UI mode loads a page from the user's server in a full-screen WebView
/// and lets that page drive the whole browse, search and detail experience.
/// The app keeps only what a page can't do as well: native playback (audio
/// passthrough, Dolby Vision, refresh-rate matching, PiP) and the remote.
///
/// The page sees `window.roxyHost` before any of its own scripts run:
///
/// ```js
/// roxyHost.version        // bridge version, an integer
/// roxyHost.serverUrl      // the signed-in server's base URL
/// roxyHost.accessToken    // the signed-in user's token
/// roxyHost.userId         // the signed-in user's id
/// roxyHost.deviceId       // this app's device id
/// roxyHost.platform       // 'android', 'androidtv', 'ios' ...
/// roxyHost.post(msg)      // sends a message to the app (below)
/// roxyHost.onBack = () => true  // optional: return true when the page
///                               // handled Back itself
/// window.addEventListener('roxyhost', e => e.detail) // events from the app
/// ```
///
/// Messages the page sends (`roxyHost.post({type: ..., ...})`):
///  - `{type: 'play', itemIds: [...], startIndex?, startPositionTicks?,
///    mediaSourceId?, audioStreamIndex?, subtitleStreamIndex?}` plays in the
///    app's native player. The page gets a `playbackEnded` event when the
///    player closes. Add `controlsUrl: '/path/osd.html'` to draw the
///    player's controls yourself: the app opens that page in a transparent
///    layer over the native picture and keeps doing everything else (decode,
///    audio, tracks, subtitles, progress reports, next up).
///  - `{type: 'player', cmd, value?}` from a controls page: `pause`,
///    `resume`, `toggle`, `seek` (value: ms), `seekBy` (value: ms, may be
///    negative), `audio` (value: stream index), `subtitle` (value: stream
///    index, -1 for off), `next`, `previous`, `stop`, `nativeControls`
///    (hand the controls back to the app).
///  - `{type: 'nativeUi'}` leaves web UI mode for this session.
///  - `{type: 'openSettings'}` opens the app's settings.
///  - `{type: 'exit'}` closes the app (Android) or leaves web UI mode.
///  - `{type: 'ready'}` tells the app the page painted, which ends the
///    app's loading state.
///
/// Events the app sends (`roxyhost` CustomEvent, `detail.type`):
///  - `playbackStarted` `{itemId}`
///  - `playbackEnded` `{itemId}`: re-read progress from the server.
///  - `resumed`: the app came back to the foreground.
///  - `player` `{itemId, positionMs, durationMs, bufferedMs, playing,
///    buffering, audioStreamIndex, subtitleStreamIndex}` to a controls page,
///    on every change and about four times a second while playing. Animate
///    between updates on the page; the bridge isn't a frame clock.
///  - `key` `{key}`: a remote key Flutter caught before the WebView did. The
///    host also dispatches a matching `keydown` on the page, so pages that
///    listen for ordinary key events need nothing extra.
class WebShellBridge {
  const WebShellBridge._();

  static const int version = 2;

  /// The handler name the page's `roxyHost.post` calls into.
  static const String handlerName = 'roxyHost';

  /// Resolves the configured web UI address against the server. An address
  /// that starts with `/` is a path on the signed-in server; anything else
  /// must be an absolute http(s) URL. Returns null when web UI mode is off
  /// or the address can't be used.
  static Uri? resolveUrl(String configured, String serverBaseUrl) {
    final value = configured.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('/')) {
      final base = Uri.tryParse(serverBaseUrl.trim());
      if (base == null || !base.hasScheme) return null;
      final basePath = base.path.endsWith('/')
          ? base.path.substring(0, base.path.length - 1)
          : base.path;
      final relative = Uri.parse(value);
      return base.replace(
        path: '$basePath${relative.path}',
        query: relative.hasQuery ? relative.query : null,
        fragment: relative.hasFragment ? relative.fragment : null,
      );
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    if (uri.host.isEmpty) return null;
    return uri;
  }

  /// The script that defines `window.roxyHost` at document start.
  static String hostScript({
    required String serverUrl,
    required String? accessToken,
    required String? userId,
    required String deviceId,
    required String platform,
    required Uri webUiUrl,
  }) {
    final config = jsonEncode(<String, Object?>{
      'version': version,
      'serverUrl': serverUrl,
      'accessToken': accessToken,
      'userId': userId,
      'deviceId': deviceId,
      'platform': platform,
    });
    final allowedOrigin = jsonEncode(webUiUrl.origin);
    final serverOrigin = jsonEncode(_safeOrigin(serverUrl));
    return '''
(function () {
  if (location.origin !== $allowedOrigin && location.origin !== $serverOrigin) return;
  if (window.roxyHost) return;
  var host = $config;
  host.onBack = null;
  host.post = function (message) {
    try {
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        return window.flutter_inappwebview.callHandler('$handlerName', message);
      }
    } catch (e) {}
    return Promise.resolve(null);
  };
  host._event = function (detail) {
    window.dispatchEvent(new CustomEvent('roxyhost', { detail: detail }));
  };
  host._key = function (key) {
    host._event({ type: 'key', key: key });
    var target = document.activeElement || document.body;
    var ev = new KeyboardEvent('keydown', { key: key, bubbles: true, cancelable: true });
    target.dispatchEvent(ev);
    target.dispatchEvent(new KeyboardEvent('keyup', { key: key, bubbles: true }));
  };
  host._back = function () {
    try {
      if (typeof host.onBack === 'function' && host.onBack() === true) return true;
    } catch (e) {}
    return false;
  };
  Object.defineProperty(window, 'roxyHost', { value: host, writable: false });
})();
''';
  }

  static String _safeOrigin(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return '';
    return uri.origin;
  }

  /// JavaScript that delivers [event] to the page.
  static String eventScript(Map<String, Object?> event) =>
      'window.roxyHost && window.roxyHost._event(${jsonEncode(event)});';

  /// JavaScript that forwards a remote key to the page.
  static String keyScript(String key) =>
      'window.roxyHost && window.roxyHost._key(${jsonEncode(key)});';

  /// JavaScript that asks the page whether it handled Back.
  static const String backScript =
      '(window.roxyHost && window.roxyHost._back()) === true';

  /// Parses a message the page posted. Returns null for anything malformed.
  static WebShellMessage? parse(Object? raw) {
    Object? value = raw;
    if (value is List && value.isNotEmpty) value = value.first;
    if (value is String) {
      try {
        value = jsonDecode(value);
      } catch (_) {
        return null;
      }
    }
    if (value is! Map) return null;
    final type = value['type'];
    if (type is! String) return null;
    switch (type) {
      case 'play':
        final ids = value['itemIds'];
        final single = value['itemId'];
        final itemIds = <String>[
          if (ids is List)
            ...ids.whereType<String>().where((s) => s.isNotEmpty),
          if (ids == null && single is String && single.isNotEmpty) single,
        ];
        if (itemIds.isEmpty) return null;
        return WebShellPlay(
          itemIds: itemIds,
          startIndex: _int(value['startIndex']) ?? 0,
          startPositionTicks: _int(value['startPositionTicks']),
          mediaSourceId: value['mediaSourceId'] is String
              ? value['mediaSourceId'] as String
              : null,
          audioStreamIndex: _int(value['audioStreamIndex']),
          subtitleStreamIndex: _int(value['subtitleStreamIndex']),
          controlsUrl:
              value['controlsUrl'] is String &&
                  (value['controlsUrl'] as String).trim().isNotEmpty
              ? (value['controlsUrl'] as String).trim()
              : null,
        );
      case 'player':
        final cmd = WebPlayerCommand.values.asNameMap()[value['cmd']];
        if (cmd == null) return null;
        return WebShellPlayerCommand(cmd, _int(value['value']));
      case 'nativeUi':
        return const WebShellSimple(WebShellAction.nativeUi);
      case 'openSettings':
        return const WebShellSimple(WebShellAction.openSettings);
      case 'exit':
        return const WebShellSimple(WebShellAction.exit);
      case 'ready':
        return const WebShellSimple(WebShellAction.ready);
      default:
        return null;
    }
  }

  static int? _int(Object? v) {
    if (v is int) return v;
    if (v is double && v.isFinite) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }
}

sealed class WebShellMessage {
  const WebShellMessage();
}

enum WebShellAction { nativeUi, openSettings, exit, ready }

class WebShellSimple extends WebShellMessage {
  const WebShellSimple(this.action);
  final WebShellAction action;
}

class WebShellPlay extends WebShellMessage {
  const WebShellPlay({
    required this.itemIds,
    this.startIndex = 0,
    this.startPositionTicks,
    this.mediaSourceId,
    this.audioStreamIndex,
    this.subtitleStreamIndex,
    this.controlsUrl,
  });

  final List<String> itemIds;
  final int startIndex;
  final int? startPositionTicks;
  final String? mediaSourceId;
  final int? audioStreamIndex;
  final int? subtitleStreamIndex;

  /// Where the page's own player controls live, or null for the app's.
  final String? controlsUrl;

  Duration get startPosition => startPositionTicks == null
      ? Duration.zero
      : Duration(microseconds: startPositionTicks! ~/ 10);
}

enum WebPlayerCommand {
  pause,
  resume,
  toggle,
  seek,
  seekBy,
  audio,
  subtitle,
  next,
  previous,
  stop,
  nativeControls,
}

class WebShellPlayerCommand extends WebShellMessage {
  const WebShellPlayerCommand(this.cmd, [this.value]);
  final WebPlayerCommand cmd;
  final int? value;
}
