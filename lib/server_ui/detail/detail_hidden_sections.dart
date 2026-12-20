// server-ui: the one value the shared Details visibility check reads, kept
// in its own import-free file so the preference layer doesn't pull in the
// server UI. The details page scope sets it while a page is mounted; without
// a manifest it stays empty and every section follows the user's settings.

/// The DetailSection ids the details page on top hides for the server.
Set<String> Function() serverUiDetailHiddenSections = _none;

Set<String> _none() => const {};
