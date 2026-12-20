// server-ui: runs the actions a search answer carries. Declarative in, one
// navigation or one request out.
//
// TODO(server-ui): unify with slice 2's detail action dispatcher at restack
// time; this is the minimal local copy for search (play, openItem, openPage,
// openUrl, launch, endpoint, search, request).

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/navigation/destinations.dart';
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
      // TODO(server-ui): `package` targeting needs an Android intent; slice 2.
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
