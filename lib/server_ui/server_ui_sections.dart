// server-ui: maps a manifest page's declarative sections onto the stock home
// row configs, so a page renders through the unchanged Home machinery. A
// pure function: same page in, same configs out.

import 'dart:convert';

import '../preference/home_section_config.dart';
import '../preference/preference_constants.dart';
import 'server_ui_endpoint_rows.dart';
import 'server_ui_manifest.dart';

/// Every stock home row type a `row` component can name, as the capability
/// handshake sends them. The media bar is the page's `mediaBar`, not a row.
Iterable<String> builtinRowVariants() => HomeSectionType.values
    .where((t) => t != HomeSectionType.none && t != HomeSectionType.mediaBar)
    .map((t) => t.serializedName);

/// The home row configs for [page], in order. Sections this client can't
/// render (unknown component or variant, bad fields) are skipped.
/// [serverId] is the active server's base URL, which dynamic rows are
/// stamped with so Home's same-server check keeps them.
List<HomeSectionConfig> homeSectionsForPage(
  ServerUiPage page, {
  required String serverId,
}) {
  final configs = <HomeSectionConfig>[];
  for (final section in page.sections) {
    final config = _configFor(section, serverId);
    if (config == null) continue;
    configs.add(config.copyWith(enabled: true, order: configs.length));
  }
  return configs;
}

HomeSectionConfig? _configFor(ServerUiSection section, String serverId) {
  switch (section.form) {
    case ServerUiSectionForm.homeSection:
      try {
        final config = HomeSectionConfig.fromJson(
          Map<String, dynamic>.from(section.json),
        );
        if (config.isBuiltin &&
            (config.type == HomeSectionType.none ||
                config.type == HomeSectionType.mediaBar)) {
          return null;
        }
        if (config.isPluginDynamic && config.serverId == null) {
          return config.copyWith(serverId: serverId);
        }
        return config;
      } catch (_) {
        return null; // A field of the wrong type: skip, don't fail the page.
      }
    case ServerUiSectionForm.component:
      return section.type == 'row' ? _rowComponent(section, serverId) : null;
    case ServerUiSectionForm.endpoint:
      final json = section.json;
      final ttl = json['ttlSeconds'];
      final row = json['row'];
      return serverUiEndpointConfig(
        serverId: serverId,
        url: json['url'] as String,
        title: json['title'] is String ? json['title'] as String : null,
        ttlSeconds: ttl is int ? ttl : null,
        row: row is int ? row : 0,
        itemTypes: [
          if (json['itemTypes'] case final List types)
            for (final t in types)
              if (t is String) t,
        ],
      );
  }
}

HomeSectionConfig? _rowComponent(ServerUiSection s, String serverId) {
  HomeSectionConfig dynamicRow(
    HomeSectionPluginSource source,
    String section,
    String? data,
  ) => HomeSectionConfig.pluginDynamic(
    serverId: serverId,
    pluginSection: section,
    pluginAdditionalData: data,
    pluginDisplayText: s.prop('title'),
    pluginSource: source,
  );

  String? id() => s.prop('id');

  switch (s.variant) {
    case 'collection':
      final i = id();
      return i == null
          ? null
          : dynamicRow(HomeSectionPluginSource.collections, 'collection', i);
    case 'genre':
      final i = id();
      return i == null
          ? null
          : dynamicRow(HomeSectionPluginSource.genres, 'genre', i);
    case 'playlist':
      final i = id();
      return i == null
          ? null
          : dynamicRow(HomeSectionPluginSource.playlists, 'playlist', i);
    case 'server':
      final section = s.prop('section');
      return section == null
          ? null
          : dynamicRow(HomeSectionPluginSource.server, section, null);
    case 'custom':
      final section = s.prop('section');
      final data = s.props['data'];
      return section == null
          ? null
          : dynamicRow(
              HomeSectionPluginSource.custom,
              section,
              data is String ? data : (data == null ? null : jsonEncode(data)),
            );
    default:
      final type = HomeSectionType.fromSerialized((s.variant ?? '').toLowerCase());
      if (type == HomeSectionType.none || type == HomeSectionType.mediaBar) {
        return null;
      }
      return HomeSectionConfig(type: type);
  }
}
