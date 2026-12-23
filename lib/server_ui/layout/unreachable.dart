// server-ui: what a page shows when the media server can't be reached while
// a server layout is active (offline, the tailnet down, a proxy answering in
// its place): "Can't reach your server" with Try Again and Back, in place of
// a raw "Server returned HTTP 404". Back (the button or the remote's) leaves
// the page; it never falls through to closing the app. Without a manifest
// the page keeps its stock error.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/navigation/destinations.dart';
import '../../util/focus/dpad_keys.dart';
import '../server_ui_controller.dart';

/// Whether [error] means the server itself didn't answer: no connection, a
/// timeout, or a gateway or proxy answering for it (404, 502, 503, 504).
bool serverUiIsUnreachable(Object? error) {
  if (error is! DioException) return false;
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.connectionError => true,
    DioExceptionType.badResponse => const {
      404,
      502,
      503,
      504,
    }.contains(error.response?.statusCode),
    _ => false,
  };
}

/// The unreachable page for [error] with a server layout active, or null:
/// the page's own error.
Widget? serverUiUnreachable(
  BuildContext context,
  Object? error, {
  required VoidCallback onRetry,
}) {
  if (ServerUiController.maybe?.manifest == null) return null;
  if (!serverUiIsUnreachable(error)) return null;
  return ServerUiUnreachable(onRetry: onRetry);
}

/// Leaves the page: back where it came from, or Home when it was the first.
void serverUiLeavePage(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  if (router == null) {
    Navigator.of(context).maybePop();
  } else if (router.canPop()) {
    router.pop();
  } else {
    router.go(Destinations.home);
  }
}

class ServerUiUnreachable extends StatelessWidget {
  const ServerUiUnreachable({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ink = AppColorScheme.onSurface;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (!event.logicalKey.isBackKey) return KeyEventResult.ignored;
        if (event is KeyDownEvent) serverUiLeavePage(context);
        return KeyEventResult.handled;
      },
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                color: ink.withValues(alpha: 0.6),
                size: 56,
              ),
              const SizedBox(height: 20),
              Text(
                l10n.carServerUnreachable,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ink,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.unableToConnectToServer,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ink.withValues(alpha: 0.65),
                  fontSize: 17,
                ),
              ),
              const SizedBox(height: 28),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    autofocus: true,
                    onPressed: onRetry,
                    child: Text(l10n.tryAgain),
                  ),
                  const SizedBox(width: 16),
                  OutlinedButton(
                    onPressed: () => serverUiLeavePage(context),
                    child: Text(l10n.back),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
