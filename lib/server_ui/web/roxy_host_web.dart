import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'roxy_host_stub.dart' show RoxyHostSession;

export 'roxy_host_stub.dart' show RoxyHostSession;

JSObject? get _host {
  final value = web.window.getProperty<JSAny?>('roxyHost'.toJS);
  return value.isA<JSObject>() ? value as JSObject : null;
}

String _str(JSObject o, String key) {
  final v = o.getProperty<JSAny?>(key.toJS);
  return v.isA<JSString>() ? (v as JSString).toDart : '';
}

RoxyHostSession? roxyHostSession() {
  final host = _host;
  if (host == null) return null;
  final session = RoxyHostSession(
    serverUrl: _str(host, 'serverUrl'),
    accessToken: _str(host, 'accessToken'),
    userId: _str(host, 'userId'),
    platform: _str(host, 'platform'),
  );
  return session.serverUrl.isEmpty ? null : session;
}

bool get roxyHostActive => _host != null;

void roxyHostPost(Map<String, Object?> message) {
  final host = _host;
  if (host == null) return;
  final json = (web.window.getProperty<JSObject>('JSON'.toJS))
      .callMethod<JSAny?>('parse'.toJS, jsonEncode(message).toJS);
  host.callMethod<JSAny?>('post'.toJS, json);
}

void roxyHostOnBack(bool Function() handler) {
  _host?.setProperty('onBack'.toJS, (() => handler().toJS).toJS);
}

void roxyHostOnEvent(void Function(Map<String, Object?> event) handler) {
  web.window.addEventListener(
    'roxyhost',
    ((web.Event e) {
      final detail = (e as web.CustomEvent).detail;
      if (detail == null) return;
      final json = (web.window.getProperty<JSObject>('JSON'.toJS))
          .callMethod<JSString>('stringify'.toJS, detail);
      final decoded = jsonDecode(json.toDart);
      if (decoded is Map<String, Object?>) handler(decoded);
    }).toJS,
  );
}
