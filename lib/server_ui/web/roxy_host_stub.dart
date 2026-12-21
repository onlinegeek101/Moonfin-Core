class RoxyHostSession {
  final String serverUrl;
  final String accessToken;
  final String userId;
  final String platform;
  const RoxyHostSession({
    required this.serverUrl,
    required this.accessToken,
    required this.userId,
    required this.platform,
  });
}

/// The hosting app's session, or null outside web UI mode.
RoxyHostSession? roxyHostSession() => null;

bool get roxyHostActive => false;

/// Sends [message] to the hosting app. No-op without one.
void roxyHostPost(Map<String, Object?> message) {}

/// [handler] answers the app's Back: true when the page handled it.
void roxyHostOnBack(bool Function() handler) {}

/// Calls [handler] with each event the app sends (`detail.type` ...).
void roxyHostOnEvent(void Function(Map<String, Object?> event) handler) {}
