// server-ui: the details page's server content, scoped to the page.
//
// `serverUiDetailScope` wraps a details page's content (one hook in
// item_detail_screen.dart). With no manifest, or no `detailContent` rules, it
// returns the stock content untouched. Otherwise it plans the item's
// sections, starts their loads, and rebuilds the page when they land.
//
// Hides reach every details style through the one visibility check they all
// share (DetailSectionVisibility.of, one hook): it adds the hidden ids of the
// details page on top, which is the last scope mounted.

import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/services/media_server_client_factory.dart';
import '../server_ui_controller.dart';
import '../server_ui_manifest.dart';
import 'detail_content_loader.dart';
import 'detail_content_rules.dart';
import 'detail_hidden_sections.dart';

final Expando<List<ServerUiDetailContentRule>> _rulesByManifest = Expando();

/// The active manifest's `detailContent` rules, parsed once per manifest.
List<ServerUiDetailContentRule> serverUiDetailRules() {
  final manifest = ServerUiController.maybe?.manifest;
  if (manifest == null) return const [];
  return _rulesByManifest[manifest] ??=
      ServerUiDetailContentRule.fromManifestSource(manifest.raw);
}

/// [build]'s content for [item], with the server's detail content in scope.
Widget serverUiDetailScope(AggregatedItem? item, WidgetBuilder build) =>
    ServerUiDetailScope(item: item, builder: build);

/// The DetailSection ids the details page on top hides. Empty without a
/// manifest.
Set<String> serverUiDetailHiddenSettingIds() {
  for (final scope in _ServerUiDetailScopeState._mounted.reversed) {
    final content = scope._content;
    if (content != null) return content.plan.hiddenSettingIds;
  }
  return const {};
}

/// The server content of the details page around [context], or null when
/// the page is stock. Reading it rebuilds the caller when content lands.
ServerUiDetailContent? serverUiDetailContentOf(BuildContext context) => context
    .dependOnInheritedWidgetOfExactType<_ServerUiDetailInherited>()
    ?.notifier;

class ServerUiDetailScope extends StatefulWidget {
  const ServerUiDetailScope({
    super.key,
    required this.item,
    required this.builder,
  });

  final AggregatedItem? item;
  final WidgetBuilder builder;

  @override
  State<ServerUiDetailScope> createState() => _ServerUiDetailScopeState();
}

class _ServerUiDetailScopeState extends State<ServerUiDetailScope> {
  static final List<_ServerUiDetailScopeState> _mounted = [];

  ServerUiDetailContent? _content;
  ServerUiManifest? _manifest;
  final _controller = ServerUiController.maybe;

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
    serverUiDetailHiddenSections = serverUiDetailHiddenSettingIds;
    _controller?.addListener(_onManifest);
  }

  void _onManifest() {
    if (_controller?.manifest != _manifest && mounted) setState(() {});
  }

  void _onContent() {
    if (mounted) setState(() {});
  }

  void _drop() {
    _content?.removeListener(_onContent);
    _content?.dispose();
    _content = null;
  }

  MediaServerClient? _clientFor(AggregatedItem item) {
    final getIt = GetIt.instance;
    if (getIt.isRegistered<MediaServerClientFactory>()) {
      final client = getIt<MediaServerClientFactory>().getClientIfExists(
        item.serverId,
      );
      if (client != null) return client;
    }
    return getIt.isRegistered<MediaServerClient>()
        ? getIt<MediaServerClient>()
        : null;
  }

  @override
  Widget build(BuildContext context) {
    _manifest = _controller?.manifest;
    final item = widget.item;
    final rules = serverUiDetailRules();
    if (item == null || rules.isEmpty) {
      _drop();
      return Builder(builder: widget.builder);
    }
    var content = _content;
    if (content == null || content.itemId != item.id) {
      _drop();
      final client = _clientFor(item);
      if (client == null) return Builder(builder: widget.builder);
      content = _content = ServerUiDetailContent(
        client: client,
        itemId: item.id,
      )..addListener(_onContent);
    }
    content.update(item, rules);
    return _ServerUiDetailInherited(
      notifier: content,
      // A fresh Builder each time, so the page's sections rebuild with the
      // new plan.
      child: Builder(builder: widget.builder),
    );
  }

  @override
  void dispose() {
    _mounted.remove(this);
    _controller?.removeListener(_onManifest);
    _drop();
    super.dispose();
  }
}

class _ServerUiDetailInherited
    extends InheritedNotifier<ServerUiDetailContent> {
  const _ServerUiDetailInherited({
    required ServerUiDetailContent super.notifier,
    required super.child,
  });
}

/// [child] with [content] in scope, planned for [item] under [rules], for
/// widget tests that drive a style without a manifest or a network.
@visibleForTesting
Widget serverUiDetailScopeForTesting({
  required ServerUiDetailContent content,
  required AggregatedItem item,
  required List<ServerUiDetailContentRule> rules,
  required WidgetBuilder builder,
}) => _TestScope(content: content, item: item, rules: rules, builder: builder);

class _TestScope extends StatefulWidget {
  const _TestScope({
    required this.content,
    required this.item,
    required this.rules,
    required this.builder,
  });

  final ServerUiDetailContent content;
  final AggregatedItem item;
  final List<ServerUiDetailContentRule> rules;
  final WidgetBuilder builder;

  @override
  State<_TestScope> createState() => _TestScopeState();
}

class _TestScopeState extends State<_TestScope> {
  @override
  void initState() {
    super.initState();
    widget.content.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.content.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.content.update(widget.item, widget.rules);
    return _ServerUiDetailInherited(
      notifier: widget.content,
      child: Builder(builder: widget.builder),
    );
  }
}
