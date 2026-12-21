import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

import '../../../util/webview_client_cert.dart';
import '../../../util/webview_environment.dart';
import 'web_player_controls.dart';
import 'web_shell_bridge.dart';
import 'web_shell_keys.dart';

/// A transparent route over the native player screen that shows a web
/// page's player controls. The native player underneath keeps the picture,
/// decoding, tracks and reporting; this layer only draws and forwards the
/// viewer's choices to [PlaybackManager].
class WebControlsRoute extends PageRoute<void> {
  WebControlsRoute({required this.url, required this.platform});

  final Uri url;
  final String platform;

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => WebControlsOverlay(url: url, platform: platform);
}

class WebControlsOverlay extends StatefulWidget {
  const WebControlsOverlay({
    super.key,
    required this.url,
    required this.platform,
  });

  final Uri url;
  final String platform;

  @override
  State<WebControlsOverlay> createState() => _WebControlsOverlayState();
}

class _WebControlsOverlayState extends State<WebControlsOverlay> {
  final MediaServerClient _client = GetIt.instance<MediaServerClient>();
  final PlaybackManager _manager = GetIt.instance<PlaybackManager>();
  final FocusNode _focusNode = FocusNode(debugLabel: 'WebControls');
  InAppWebViewController? _controller;
  Timer? _tick;
  final List<StreamSubscription<Object?>> _subs = [];
  Map<String, Object?>? _lastState;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _subs.add(_manager.backendChangedStream.listen((_) => _watchBackend()));
    _watchBackend();
    // Position moves on its own; the page animates between these.
    _tick = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _pushState(),
    );
  }

  void _watchBackend() {
    while (_subs.length > 1) {
      unawaited(_subs.removeLast().cancel());
    }
    final backend = _manager.backend;
    if (backend == null) return;
    _subs
      ..add(backend.playingStream.listen((_) => _pushState(force: true)))
      ..add(backend.bufferingStream.listen((_) => _pushState(force: true)))
      ..add(backend.durationStream.listen((_) => _pushState(force: true)));
  }

  @override
  void dispose() {
    _tick?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _focusNode.dispose();
    // The overlay is gone (closed, or swept away with the player): the
    // native controls take over again.
    WebPlayerControls.active.value = false;
    super.dispose();
  }

  Map<String, Object?> _state() {
    final backend = _manager.backend;
    final item = _manager.queueService.currentItem;
    String? itemId;
    try {
      itemId = (item as dynamic)?.id as String?;
    } catch (_) {}
    return <String, Object?>{
      'type': 'player',
      'itemId': itemId,
      'positionMs': backend?.position.inMilliseconds ?? 0,
      'durationMs': backend?.duration.inMilliseconds ?? 0,
      'bufferedMs': backend?.buffer.inMilliseconds ?? 0,
      'playing': backend?.isPlaying ?? false,
      'buffering': backend?.isBuffering ?? false,
      'audioStreamIndex': _manager.audioStreamIndex,
      'subtitleStreamIndex': _manager.subtitleStreamIndex,
    };
  }

  void _pushState({bool force = false}) {
    final controller = _controller;
    if (controller == null) return;
    final state = _state();
    final last = _lastState;
    // While paused nothing moves, so skip identical updates.
    if (!force &&
        last != null &&
        state['playing'] == false &&
        last['positionMs'] == state['positionMs'] &&
        last['buffering'] == state['buffering']) {
      return;
    }
    _lastState = state;
    unawaited(
      controller
          .evaluateJavascript(source: WebShellBridge.eventScript(state))
          .catchError((_) => null),
    );
  }

  Future<Object?> _onMessage(List<dynamic> args) async {
    final message = WebShellBridge.parse(args);
    if (message is! WebShellPlayerCommand) {
      if (message is WebShellSimple && message.action == WebShellAction.ready) {
        _pushState(force: true);
        return true;
      }
      return false;
    }
    final v = message.value;
    switch (message.cmd) {
      case WebPlayerCommand.pause:
        await _manager.pause();
      case WebPlayerCommand.resume:
        await _manager.resume();
      case WebPlayerCommand.toggle:
        if (_manager.backend?.isPlaying ?? false) {
          await _manager.pause();
        } else {
          await _manager.resume();
        }
      case WebPlayerCommand.seek:
        if (v != null) await _manager.seekTo(Duration(milliseconds: v));
      case WebPlayerCommand.seekBy:
        if (v != null) {
          final pos = _manager.backend?.position ?? Duration.zero;
          final target = pos + Duration(milliseconds: v);
          await _manager.seekTo(
            target < Duration.zero ? Duration.zero : target,
          );
        }
      case WebPlayerCommand.audio:
        if (v != null) await _manager.changeAudioTrack(v);
      case WebPlayerCommand.subtitle:
        if (v == null || v < 0) {
          await _manager.disableSubtitles();
        } else {
          await _manager.changeSubtitleTrack(v);
        }
      case WebPlayerCommand.next:
        await _manager.next();
      case WebPlayerCommand.previous:
        await _manager.previous();
      case WebPlayerCommand.stop:
        WebPlayerControls.requestExit();
      case WebPlayerCommand.nativeControls:
        _handBack();
    }
    _pushState(force: true);
    return true;
  }

  /// Leaves the native player screen in charge, with its own controls.
  void _handBack() {
    WebPlayerControls.active.value = false;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _onBack() async {
    final controller = _controller;
    if (controller != null) {
      try {
        final handled = await controller.evaluateJavascript(
          source: WebShellBridge.backScript,
        );
        if (handled == true) return;
      } catch (_) {}
    }
    WebPlayerControls.requestExit();
  }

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

  void _fail() {
    // A controls page that can't load must never strand the viewer with no
    // controls at all.
    if (_failed) return;
    _failed = true;
    _handBack();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_onBack());
      },
      child: Material(
        type: MaterialType.transparency,
        child: Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _onKey,
          child: UnscaledPlatformView(
            child: InAppWebView(
              key: const ValueKey('web-ui-controls'),
              webViewEnvironment: gWebViewEnvironment,
              initialUrlRequest: URLRequest(url: WebUri.uri(widget.url)),
              initialUserScripts: UnmodifiableListView([
                UserScript(
                  source: WebShellBridge.hostScript(
                    serverUrl: _client.baseUrl,
                    accessToken: _client.accessToken,
                    userId: _client.userId,
                    deviceId: _client.deviceInfo.id,
                    platform: widget.platform,
                    webUiUrl: widget.url,
                  ),
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                ),
              ]),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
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
              onRenderProcessGone: (controller, detail) => _fail(),
              onReceivedError: (controller, request, error) {
                if (request.isForMainFrame == true) _fail();
              },
              onReceivedHttpError: (controller, request, response) {
                if (request.isForMainFrame == true) _fail();
              },
              onReceivedServerTrustAuthRequest: gAllowSelfSignedCertificates
                  ? (controller, challenge) async => ServerTrustAuthResponse(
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
