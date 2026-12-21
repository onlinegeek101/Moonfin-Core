// server-ui: Roxy's web build inside a Moonfin app in web UI mode
// (Roxy-lite). The app injects `window.roxyHost` before the page runs; see
// lib/ui/screens/web_shell/web_shell_bridge.dart in Moonfin for the contract.
// With a host the page signs in with the app's session, plays video in the
// app's native player and lets the app's Back fall through to it.
export 'roxy_host_stub.dart' if (dart.library.js_interop) 'roxy_host_web.dart';
