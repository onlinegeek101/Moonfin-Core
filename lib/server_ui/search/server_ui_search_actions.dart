// server-ui: runs the actions a search answer carries. Declarative in, one
// navigation or one request out.
//
// `launch` goes through slice 2's launcher (an explicit Android intent, so
// `package` can pick the app), then falls back to opening the URL. The rest
// (play, openItem, openPage, openUrl, endpoint, search, request) need
// nothing from the detail dispatcher.

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/navigation/destinations.dart';
import '../actions/detail_rules.dart';
import '../actions/server_ui_apps.dart';
import '../server_ui_controller.dart';
import 'server_ui_search_answer.dart';
import 'server_ui_search_http.dart';

/// Schemes an answer may hand to the system. Deep links (`nflx://…`) are
/// allowed for `launch`; local files and scripts never are.
const _blockedSchemes = {'file', 'content', 'javascript', 'data', 'intent'};

Future<void> runServerUiSearchAction(
  BuildContext context,
  ServerUiSearchAction action, {
  required void Function(String q) search,
}) async {
  switch (action.type) {
    case 'play':
      await context.push(Destinations.item(action.itemId!, autoPlay: true));
    case 'openItem':
      await context.push(Destinations.item(action.itemId!));
    case 'openPage':
      final controller = ServerUiController.maybe;
      if (controller?.manifest?.page(action.page) == null) return;
      context.go(controller!.pageRoute(action.page!));
    case 'openUrl' || 'launch':
      final uri = Uri.tryParse(action.url!);
      if (uri == null || _blockedSchemes.contains(uri.scheme)) return;
      if (action.type == 'openUrl' &&
          uri.scheme != 'https' &&
          uri.scheme != 'http') {
        return;
      }
      if (action.type == 'launch' &&
          await serverUiLaunchIntent(
            ServerUiLaunch(
              action: serverUiViewIntent,
              data: action.url,
              package: action.package,
            ),
          )) {
        return;
      }
      // Not Android, or nothing handles the intent: let the system pick.
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    case 'endpoint':
      await _callEndpoint(context, action);
    case 'search':
      search(action.q!);
    case 'request':
      await context.push(
        Destinations.seerrMedia(
          action.tmdb!,
          mediaType: action.mediaType == 'tv' ? 'tv' : 'movie',
        ),
      );
  }
}

Future<void> _callEndpoint(
  BuildContext context,
  ServerUiSearchAction action,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = AppLocalizations.of(context);
  String text;
  try {
    text =
        await serverUiSearchCallEndpoint(action) ?? action.label ?? l10n.done;
  } catch (e) {
    debugPrint('[ServerUi] search action endpoint failed: $e');
    text = l10n.error;
  }
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
