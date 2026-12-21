enum CastTargetKind {
  jellyfinSession,
  googleCast,
  airPlay,
  dlna,

  /// A paired linked player (a phone left in a car), reached through the
  /// server or over Nearby.
  linkedPlayer,
}

class CastTarget {
  final String id;
  final CastTargetKind kind;
  final String title;
  final String subtitle;

  const CastTarget({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle = '',
  });
}
