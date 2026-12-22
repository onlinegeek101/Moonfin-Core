import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import '../../../data/models/aggregated_item.dart';
import '../../../data/services/log_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/webview_client_cert.dart';
import '../../../util/webview_environment.dart';
import '../../navigation/destinations.dart';
import '../../navigation/playback_launcher.dart';
import '../../screensaver/screensaver_controller.dart';
import '../../widgets/overlay_sheet.dart';
import 'web_controls_overlay.dart';
import 'web_player_controls.dart';
import 'web_shell_bridge.dart';
import 'web_shell_keys.dart';

/// Whether web UI mode replaces the native Home on this device right now.
class WebShellGate {
  const WebShellGate._();

  /// Set when the viewer leaves web UI mode from the page or the error
  /// screen. It lasts until the app restarts, so a broken page can never
  /// lock anyone out of the native UI.
  static bool declinedThisSession = false;

  /// tvOS has no WebKit, the web build is already a web UI, and the WebView
  /// plugin has no Linux build.
  static bool get supported =>
      !PlatformDetection.isWeb &&
      !PlatformDetection.isAppleTV &&
      !PlatformDetection.isLinux;

  static bool get active {
    if (!supported || declinedThisSession) return false;
    final prefs = GetIt.instance<UserPreferences>();
    return prefs.get(UserPreferences.webUiUrl).trim().isNotEmpty;
  }
}

/// Full-screen host for a web UI served from the user's server. The page
/// draws everything except playback, which it hands to the native player
/// through [WebShellBridge].
class WebShellScreen extends StatefulWidget {
  const WebShellScreen({super.key});

  @override
  State<WebShellScreen> createState() => _WebShellScreenState();
}

class _WebShellScreenState extends State<WebShellScreen> {
  final MediaServerClient _client = GetIt.instance<MediaServerClient>();
  final FocusNode _focusNode = FocusNode(debugLabel: 'WebShell');
  InAppWebViewController? _controller;
  AppLifecycleListener? _lifecycle;
  Uri? _url;
  String? _error;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    final configured = GetIt.instance<UserPreferences>().get(
      UserPreferences.webUiUrl,
    );
    _url = WebShellBridge.resolveUrl(configured, _client.baseUrl);
    if (_url == null) {
      _error = 'The web UI address "$configured" is not a valid URL.';
    }
    _lifecycle = AppLifecycleListener(
      onResume: () => _send(<String, Object?>{'type': 'resumed'}),
    );
    // The app's back chain sees this screen as the last page and would offer
    // to exit; the page decides first instead, while this screen is on top
    // (the native player above it keeps its own Back).
    InlineBackInterceptor.push(_interceptBack, wouldHandle: _isOnTop);
    _screensaver?.setWebUiPresented(true);
    if (_webUiDebug && PlatformDetection.isAndroid) {
      unawaited(
        InAppWebViewController.setWebContentsDebuggingEnabled(true)
            .catchError((_) {}),
      );
    }
  }

  /// `--dart-define=WEB_UI_DEBUG=true` makes the page inspectable over adb
  /// (chrome://inspect) in a release build, for measuring on a device.
  static const bool _webUiDebug = bool.fromEnvironment('WEB_UI_DEBUG');

  final ScreensaverController? _screensaver =
      GetIt.instance.isRegistered<ScreensaverController>()
          ? GetIt.instance<ScreensaverController>()
          : null;

  bool _isOnTop() => mounted && (ModalRoute.of(context)?.isCurrent ?? false);

  bool _interceptBack() {
    if (!_isOnTop()) return false;
    if (_error != null) {
      _leaveWebUi();
    } else {
      unawaited(_onBack());
    }
    return true;
  }

  @override
  void dispose() {
    InlineBackInterceptor.remove(_interceptBack);
    _screensaver?.setWebUiPresented(false);
    _lifecycle?.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String get _platform {
    if (PlatformDetection.isAndroid) {
      return PlatformDetection.isTV ? 'androidtv' : 'android';
    }
    if (PlatformDetection.isIOS) return 'ios';
    if (PlatformDetection.isMacOS) return 'macos';
    if (PlatformDetection.isWindows) return 'windows';
    if (PlatformDetection.isLinux) return 'linux';
    return 'unknown';
  }

  List<UserScript> get _userScripts => [
    UserScript(
      source: WebShellBridge.hostScript(
        serverUrl: _client.baseUrl,
        accessToken: _client.accessToken,
        userId: _client.userId,
        deviceId: _client.deviceInfo.id,
        platform: _platform,
        webUiUrl: _url!,
      ),
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    ),
  ];

  void _send(Map<String, Object?> event) {
    final controller = _controller;
    if (controller == null) return;
    unawaited(
      controller
          .evaluateJavascript(source: WebShellBridge.eventScript(event))
          .catchError((_) => null),
    );
  }

  Future<Object?> _onMessage(List<dynamic> args) async {
    final message = WebShellBridge.parse(args);
    switch (message) {
      case null:
        return false;
      case WebShellPlay():
        unawaited(_play(message));
        return true;
      case WebShellSimple(action: WebShellAction.nativeUi):
        _leaveWebUi();
        return true;
      case WebShellSimple(action: WebShellAction.openSettings):
        if (mounted) unawaited(context.push(Destinations.settings));
        return true;
      case WebShellSimple(action: WebShellAction.exit):
        if (PlatformDetection.isAndroid) {
          unawaited(SystemNavigator.pop());
        } else {
          _leaveWebUi();
        }
        return true;
      case WebShellSimple(action: WebShellAction.ready):
        return true;
      case WebShellPlayerCommand():
        // Only a controls page over the player sends these.
        return false;
    }
  }

  void _leaveWebUi() {
    WebShellGate.declinedThisSession = true;
    if (mounted) context.go(Destinations.home);
  }

  /// Plays the page's items in the native player, the way a remote control
  /// Play command from another client does.
  Future<void> _play(WebShellPlay play) async {
    if (_playing || !mounted) return;
    _playing = true;
    final log = GetIt.instance<LogService>();
    try {
      final serverId = GetIt.instance<SessionRepository>().activeServerId;
      if (serverId == null) return;
      final loaded = await Future.wait(
        play.itemIds.map((id) async {
          try {
            final data = await _client.itemsApi.getItem(id);
            return AggregatedItem(id: id, serverId: serverId, rawData: data);
          } catch (_) {
            return null;
          }
        }),
      );
      final items = loaded.whereType<AggregatedItem>().toList();
      if (items.isEmpty || !mounted) return;
      final startIndex = play.startIndex.clamp(0, items.length - 1).toInt();
      final item = items[startIndex];
      final mediaType = item.rawData['MediaType'] as String?;
      final isAudio =
          item.type == 'Audio' ||
          item.type == 'AudioBook' ||
          mediaType == 'Audio';
      final manager = GetIt.instance<PlaybackManager>();
      _send(<String, Object?>{'type': 'playbackStarted', 'itemId': item.id});
      final controlsUrl = isAudio || play.controlsUrl == null
          ? null
          : WebShellBridge.resolveUrl(play.controlsUrl!, _client.baseUrl);
      WebPlayerControls.active.value = controlsUrl != null;
      final launched = launchPlayerWhilePreparing(
        context,
        manager: manager,
        destination: isAudio
            ? Destinations.audioPlayer
            : Destinations.videoPlayer,
        startPlayback: (session) => runPlaybackStart(session, () async {
          await manager.playItems(
            items,
            startIndex: startIndex,
            startPosition: play.startPosition,
            audioStreamIndex: play.audioStreamIndex,
            subtitleStreamIndex: play.subtitleStreamIndex,
            mediaSourceId: play.mediaSourceId,
            pinMediaSource: play.mediaSourceId != null,
            audioSelectionExplicit: play.audioStreamIndex != null,
            subtitleSelectionExplicit: play.subtitleStreamIndex != null,
          );
          return true;
        }),
      );
      if (controlsUrl != null) unawaited(_showWebControls(controlsUrl));
      await launched;
      _send(<String, Object?>{'type': 'playbackEnded', 'itemId': item.id});
    } catch (e) {
      log.log(
        LogCategory.playback,
        'Web UI: play request failed: $e',
        level: LogLevel.warning,
      );
      _send(<String, Object?>{'type': 'playbackEnded', 'error': '$e'});
    } finally {
      WebPlayerControls.active.value = false;
      _playing = false;
      if (mounted) _focusNode.requestFocus();
    }
  }

  /// Puts the page's player controls over the native player once its route
  /// is up. The native screen keeps its own controls hidden meanwhile.
  Future<void> _showWebControls(Uri url) async {
    // The player route is pushed in the same frame the launch starts.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !WebPlayerControls.active.value) return;
    unawaited(
      Navigator.of(
        context,
        rootNavigator: true,
      ).push(WebControlsRoute(url: url, platform: _platform)),
    );
  }

  Future<void> _onBack() async {
    final controller = _controller;
    if (controller != null) {
      try {
        final handled = await controller.evaluateJavascript(
          source: WebShellBridge.backScript,
        );
        if (handled == true) return;
        if (await controller.canGoBack()) {
          await controller.goBack();
          return;
        }
      } catch (_) {}
    }
    if (PlatformDetection.isAndroid) {
      await SystemNavigator.pop();
    }
  }

  /// Remote keys that reach Flutter instead of the WebView go to the page as
  /// ordinary key events.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = webShellForwardedKeys[event.logicalKey];
    final controller = _controller;
    if (key == null || controller == null) return KeyEventResult.ignored;
    unawaited(
      controller
          .evaluateJavascript(source: WebShellBridge.keyScript(key))
          .catchError((_) => null),
    );
    return KeyEventResult.handled;
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  Widget _buildError(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              style: const TextStyle(color: Colors.white, fontSize: 18),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 16,
              children: [
                if (_url != null)
                  FilledButton(
                    autofocus: true,
                    onPressed: () => setState(() => _error = null),
                    child: Text(l10n.retry),
                  ),
                OutlinedButton(
                  autofocus: _url == null,
                  onPressed: _leaveWebUi,
                  child: Text(l10n.webUiUseNativeUi),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_error != null) {
          _leaveWebUi();
          return;
        }
        unawaited(_onBack());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _error != null
            ? _buildError(context)
            : Focus(
                focusNode: _focusNode,
                autofocus: true,
                onKeyEvent: _onKey,
                child: UnscaledPlatformView(
                  child: InAppWebView(
                    key: const ValueKey('web-ui-shell'),
                    webViewEnvironment: gWebViewEnvironment,
                    initialUrlRequest: URLRequest(url: WebUri.uri(_url!)),
                    initialUserScripts: UnmodifiableListView(_userScripts),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      databaseEnabled: true,
                      mediaPlaybackRequiresUserGesture: false,
                      allowsInlineMediaPlayback: true,
                      allowsPictureInPictureMediaPlayback: true,
                      supportZoom: false,
                      transparentBackground: true,
                      useHybridComposition: true,
                    ),
                    onWebViewCreated: (controller) {
                      _controller = controller;
                      controller.addJavaScriptHandler(
                        handlerName: WebShellBridge.handlerName,
                        callback: _onMessage,
                      );
                    },
                    onRenderProcessGone: (controller, detail) {
                      _controller = null;
                      _fail('The web UI stopped unexpectedly.');
                    },
                    onReceivedError: (controller, request, error) {
                      if (request.isForMainFrame == true) {
                        _fail(
                          'Could not load the web UI. (${error.description})',
                        );
                      }
                    },
                    onReceivedHttpError: (controller, request, response) {
                      if (request.isForMainFrame == true) {
                        _fail(
                          'Could not load the web UI. '
                          '(HTTP ${response.statusCode})',
                        );
                      }
                    },
                    onReceivedServerTrustAuthRequest:
                        gAllowSelfSignedCertificates
                        ? (controller, challenge) async =>
                              ServerTrustAuthResponse(
                                action:
                                    acceptsUntrustedCertificate(
                                      challenge.protectionSpace.host,
                                    )
                                    ? ServerTrustAuthResponseAction.PROCEED
                                    : ServerTrustAuthResponseAction.CANCEL,
                              )
                        : null,
                    onReceivedClientCertRequest: clientCertificateResponse,
                  ),
                ),
              ),
      ),
    );
  }
}
