import '../models/aggregated_item.dart';
import 'auto_download_planner.dart';

/// What one Keep watching offline check decided.
class WatchingDownloadPlan {
  const WatchingDownloadPlan({
    this.wanted = const [],
    this.toQueue = const [],
    this.toDeleteIds = const [],
    this.blocked = const [],
  });

  /// Everything the rows ask for, in priority order.
  final List<AggregatedItem> wanted;

  /// Wanted items not on the phone or in flight that fit the storage budget.
  final List<AggregatedItem> toQueue;

  /// Downloads this feature made whose item has left the rows.
  final List<String> toDeleteIds;

  /// Wanted items that did not fit the storage budget, in order.
  final List<AggregatedItem> blocked;
}

/// Whether [item] is a real file a download can play offline. Items whose
/// source is a link (a `.strm` stub, an HTTP or remote source, such as a
/// "Play on Netflix" entry) download as a tiny file that only holds the
/// link, so they are left out.
bool isOfflinePlayable(AggregatedItem item) {
  final sources = item.rawData['MediaSources'];
  if (sources is! List || sources.isEmpty) return false;
  final source = sources.first;
  if (source is! Map) return false;
  final protocol = source['Protocol']?.toString().toLowerCase();
  if (protocol != null && protocol != 'file') return false;
  if (source['IsRemote'] == true) return false;
  final path = (source['Path'] ?? item.rawData['Path'])
      ?.toString()
      .toLowerCase();
  if (path != null && (path.endsWith('.strm') || path.startsWith('http'))) {
    return false;
  }
  return true;
}

/// Decides what Keep watching offline holds on the phone: the server's
/// Continue Watching row, then for each show in it or in Next Up the
/// episode to watch next and the ones after it, up to [episodesAhead] per
/// show.
///
/// Pure, like [planAutoDownload]: every input is a snapshot.
///
/// - [continueWatching] and [nextUp] are the rows as the server sent them,
///   most important first; that order is the queue order, so a full phone
///   keeps the front of the rows.
/// - [episodesBySeries] holds every episode of each show in the rows.
///   A show missing from it (its fetch failed) still keeps the row's own
///   episode, and [complete] false holds every delete back, because a
///   partial picture must never remove something still wanted.
/// - Only downloads in [owned] (made by this feature, item id to series id)
///   are deleted, never the one in [playingItemId] or one whose item or
///   series is in [keptIds].
WatchingDownloadPlan planWatchingDownloads({
  required List<AggregatedItem> continueWatching,
  required List<AggregatedItem> nextUp,
  required Map<String, List<AggregatedItem>> episodesBySeries,
  required int episodesAhead,
  required Set<String> downloadedIds,
  required Set<String> inFlightIds,
  required Map<String, String?> owned,
  required int? storageBudgetBytes,
  required int Function(AggregatedItem item) sizeOf,
  bool complete = true,
  String? playingItemId,
  Set<String> keptIds = const {},
}) {
  final wanted = <AggregatedItem>[];
  final seen = <String>{};
  void want(AggregatedItem item) {
    if (seen.add(item.id)) wanted.add(item);
  }

  // Shows in the order the rows first name them, with the episode the row
  // points at, which is where the show picks up.
  final shows = <String, AggregatedItem>{};
  for (final item in [...continueWatching, ...nextUp]) {
    if (item.type == 'Episode') {
      final seriesId = item.seriesId;
      if (seriesId != null) shows.putIfAbsent(seriesId, () => item);
    } else if ((item.type == 'Movie' || item.type == 'Video') &&
        isOfflinePlayable(item)) {
      want(item);
    }
  }
  final ahead = episodesAhead < 1 ? 1 : episodesAhead;
  for (final MapEntry(key: seriesId, value: start) in shows.entries) {
    final episodes = episodesBySeries[seriesId];
    if (episodes == null) {
      if (isOfflinePlayable(start)) want(start);
      continue;
    }
    final ordered = [...episodes]..sort(airedOrder);
    var index = ordered.indexWhere((e) => e.id == start.id);
    if (index < 0) {
      // The row's episode isn't in the list (moved or removed): start it
      // on its own and leave the rest to the next check.
      if (isOfflinePlayable(start)) want(start);
      continue;
    }
    var taken = 0;
    for (; index < ordered.length && taken < ahead; index++) {
      final episode = ordered[index];
      // The row's own episode counts even when it is a rewatch.
      if (!isOfflinePlayable(episode) ||
          (episode.id != start.id &&
              (episode.isPlayed || !isDownloadableEpisode(episode)))) {
        continue;
      }
      want(episode);
      taken++;
    }
  }

  final queueable = [
    for (final item in wanted)
      if (!downloadedIds.contains(item.id) && !inFlightIds.contains(item.id))
        item,
  ];
  final (toQueue, blocked) = fitStorageBudget(
    queueable,
    budgetBytes: storageBudgetBytes,
    sizeOf: sizeOf,
  );

  final toDeleteIds = complete
      ? [
          for (final MapEntry(key: id, value: seriesId) in owned.entries)
            if (!seen.contains(id) &&
                id != playingItemId &&
                !keptIds.contains(id) &&
                !(seriesId != null && keptIds.contains(seriesId)) &&
                downloadedIds.contains(id))
              id,
        ]
      : const <String>[];

  return WatchingDownloadPlan(
    wanted: wanted,
    toQueue: toQueue,
    toDeleteIds: toDeleteIds,
    blocked: blocked,
  );
}
