import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart' as pkg;
import 'package:path_provider/path_provider.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote_access_types.dart';

export 'remote_access_types.dart';

const _libName = 'libroxytailnet.so';
const _prefsKey = 'remote_access.enrollment';
const _apiVersion = 1;

/// The localhost port the tunnel prefers, so image cache URLs stay the same
/// between runs. Another free port is used when it is taken.
const _preferredPort = 47896;

/// Android only: runs Tailscale inside the app and points the session at a
/// localhost forward to the server when the home address doesn't answer.
class RemoteAccessService extends ChangeNotifier {
  RemoteAccessService._();
  static final RemoteAccessService instance = RemoteAccessService._();

  RemoteAccessEnrollment? _enrollment;
  bool _loaded = false;
  int? _port;
  Map<String, int> _routePorts = const {};
  Future<int>? _starting;

  bool get supported => Platform.isAndroid && _abi != null;

  /// The localhost URL the tunnel answers at, once it is running.
  String? get activeTunnelUrl =>
      _port == null ? null : 'http://127.0.0.1:$_port';

  /// [url] moved onto the tunnel when its origin is one of the enrollment's
  /// extra routes and the tunnel is in use; otherwise [url] unchanged.
  Uri rewrite(Uri url) {
    if (_port == null || _routePorts.isEmpty || !url.hasScheme) return url;
    final port = _routePorts[url.origin];
    if (port == null) return url;
    return url.replace(scheme: 'http', host: '127.0.0.1', port: port);
  }

  static String? get _abi => switch (Abi.current()) {
    Abi.androidArm64 => 'arm64-v8a',
    Abi.androidArm => 'armeabi-v7a',
    Abi.androidX64 => 'x86_64',
    _ => null,
  };

  Future<void> _load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null) {
      try {
        _enrollment = RemoteAccessEnrollment.fromJson(jsonDecode(raw));
      } catch (_) {}
    }
    _loaded = true;
  }

  RemoteAccessEnrollment? enrollmentFor(String serverId) {
    final e = _enrollment;
    return e != null && e.serverId == serverId ? e : null;
  }

  /// Loads the saved enrollment. Call once at startup before [routeFor].
  Future<void> init() => _load();

  static Future<Directory> _root() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/tailnet');
  }

  static Future<File> _libFile() async =>
      File('${(await _root()).path}/${_abi ?? 'none'}/$_libName');

  /// Whether this build ships the engine inside the APK (see
  /// android/app/build.gradle.kts, roxyBundleTailnet). A device set up from a
  /// setup link has no server to download it from before it joins.
  static bool get bundledEngine => _bundled ??= () {
    try {
      DynamicLibrary.open(_libName);
      return true;
    } catch (_) {
      return false;
    }
  }();
  static bool? _bundled;

  /// The engine to load: a downloaded one when there is one, else the one
  /// in the APK. Null when there is neither.
  static Future<({String path, bool downloaded})?> _engine() async {
    final file = await _libFile();
    if (file.existsSync()) return (path: file.path, downloaded: true);
    if (bundledEngine) return (path: _libName, downloaded: false);
    return null;
  }

  static Future<String> _stateDir() async {
    final dir = Directory('${(await _root()).path}/state');
    await dir.create(recursive: true);
    return dir.path;
  }

  /// The plugin answers only the apps on its allowed list, which it reads
  /// from this header (the Android application id).
  static String? _appId;
  static Future<String> _appHeader() async =>
      _appId ??= (await pkg.PackageInfo.fromPlatform()).packageName;

  Future<Dio> _dio(MediaServerClient client) async => Dio(
    BaseOptions(
      baseUrl: client.baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 60),
      headers: {
        ...serverAuthHeaders(client),
        'X-Tailscale-Access-App': await _appHeader(),
      },
    ),
  );

  /// What the server's Tailscale Access plugin offers, or null when the
  /// plugin isn't installed.
  Future<RemoteAccessServerInfo?> serverInfo(MediaServerClient client) async {
    try {
      final res = await (await _dio(client))
          .get<dynamic>('/TailscaleAccess/Info');
      return RemoteAccessServerInfo.fromJson(res.data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  /// The one-tap setup: download the engine, get a key from the server,
  /// join the tailnet. Run it while the server answers (at home, say).
  Future<void> enable({
    required String serverId,
    required MediaServerClient client,
    void Function(String step)? onStep,
  }) async {
    await _load();
    final abi = _abi;
    if (!Platform.isAndroid || abi == null) {
      throw const RemoteAccessException('Not available on this device');
    }
    onStep?.call('Checking the server');
    final info = await serverInfo(client);
    if (info == null) {
      throw const RemoteAccessException(
        'The server needs the Tailscale Access plugin',
      );
    }
    if (!info.configured) {
      throw const RemoteAccessException(
        "The server's Tailscale Access plugin isn't set up yet",
      );
    }
    if (!info.allowed) {
      throw const RemoteAccessException(
        "This account isn't allowed to use remote access",
      );
    }
    final lib = info.clients[abi];
    if (lib == null) {
      throw RemoteAccessException('The server has no engine for $abi');
    }

    onStep?.call('Downloading (${(lib.size / 1048576).toStringAsFixed(0)} MB)');
    await _download(client, lib.path, lib.sha256);

    onStep?.call('Getting a key');
    final res = await (await _dio(client)).post<dynamic>(
      '/TailscaleAccess/Enroll',
      data: {'DeviceName': client.deviceInfo.name},
    );
    final data = res.data;
    if (data is! Map || data['authKey'] is! String) {
      throw const RemoteAccessException('The server sent no key');
    }

    onStep?.call('Joining');
    await _stop();
    // A node from an earlier enrollment would ignore the new key.
    final state = Directory(await _stateDir());
    if (state.existsSync()) await state.delete(recursive: true);
    final enrollment = RemoteAccessEnrollment(
      serverId: serverId,
      target: data['target'] as String? ?? info.target,
      acceptRoutes: data['acceptRoutes'] == true,
      controlUrl: data['controlUrl'] as String? ?? '',
      librarySha256: lib.sha256,
      hostname: _hostname(client.deviceInfo.name),
      routes: RemoteAccessEnrollment.parseRoutes(data['routes']),
    );
    await _start(enrollment, authKey: data['authKey'] as String);
    _enrollment = enrollment;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(enrollment.toJson()));
    notifyListeners();
  }

  Future<void> _download(
    MediaServerClient client,
    String path,
    String sha256Hex,
  ) async {
    final file = await _libFile();
    if (file.existsSync() && await _sha256(file) == sha256Hex) return;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.part');
    if (tmp.existsSync()) await tmp.delete();
    await (await _dio(client)).download('/$path', tmp.path);
    final got = await _sha256(tmp);
    if (got != sha256Hex) {
      await tmp.delete();
      throw const RemoteAccessException(
        "The downloaded engine didn't match the server's checksum",
      );
    }
    if (file.existsSync()) {
      await _chmod(file.path, '600');
      await file.delete();
    }
    await tmp.rename(file.path);
    // Android 14+ expects dynamically loaded code to be read-only.
    await _chmod(file.path, '400');
  }

  static Future<String> _sha256(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  static Future<void> _chmod(String path, String mode) async {
    try {
      await Process.run('chmod', [mode, path]);
    } catch (_) {}
  }

  /// [address] when it answers, otherwise the tunnel's localhost URL for an
  /// enrolled server. Never throws: a tunnel that can't start leaves
  /// [address] in place.
  Future<String> routeFor(String serverId, String address) async {
    await _load();
    final e = enrollmentFor(serverId);
    if (e == null || !supported) return address;
    if (await _answers(address)) return address;
    try {
      final port = await (_starting ??= _start(e));
      return _onTunnel(address, port, basePath: e.basePath);
    } catch (err) {
      debugPrint('Remote access: tunnel failed: $err');
      return address;
    } finally {
      _starting = null;
    }
  }

  /// [address] with its origin moved onto the tunnel's localhost port,
  /// keeping any path (a server behind a reverse proxy at /jellyfin, say).
  static String _onTunnel(String address, int port, {String basePath = ''}) {
    final u = Uri.tryParse(address);
    if (u == null || u.host.isEmpty) return 'http://127.0.0.1:$port$basePath';
    var out = u.replace(scheme: 'http', host: '127.0.0.1', port: port);
    if (basePath.isNotEmpty) out = out.replace(path: basePath);
    final s = out.toString();
    return s.endsWith('/') ? s.substring(0, s.length - 1) : s;
  }

  /// Joins the tailnet with a one-time [authKey] from a setup link, without
  /// any server reachable yet, and returns [serverUrl] as reached through the
  /// tunnel. Call [bindServer] once the server is saved, or the join is
  /// forgotten on the next start.
  String? _joinedKey;

  Future<String> joinWithKey({
    required String authKey,
    required String serverUrl,
    required String target,
    required String deviceName,
    String controlUrl = '',
    bool acceptRoutes = false,
  }) async {
    await _load();
    if (!supported) {
      throw const RemoteAccessException('Not available on this device');
    }
    if (await _engine() == null) {
      throw const RemoteAccessException(
        'This build of Roxy has no built-in Tailscale',
      );
    }
    // "Try again" after a later step failed: the one-time key is spent, so
    // keep the node it already joined.
    if (_joinedKey == authKey && _port != null && _enrollment?.target == target) {
      return _onTunnel(serverUrl, _port!);
    }
    await _stop();
    // A node from an earlier enrollment would ignore the new key.
    final state = Directory(await _stateDir());
    if (state.existsSync()) await state.delete(recursive: true);
    final linkPath = Uri.tryParse(serverUrl)?.path ?? '';
    final pending = RemoteAccessEnrollment(
      basePath: linkPath.endsWith('/')
          ? linkPath.substring(0, linkPath.length - 1)
          : linkPath,
      serverId: '',
      target: target,
      acceptRoutes: acceptRoutes,
      controlUrl: controlUrl,
      librarySha256: '',
      hostname: _hostname(deviceName),
    );
    final port = await _start(pending, authKey: authKey);
    _enrollment = pending;
    _joinedKey = authKey;
    return _onTunnel(serverUrl, port);
  }

  /// Ties the node from [joinWithKey] to [serverId] and saves it, so later
  /// sessions on that server use the tunnel whenever its address doesn't
  /// answer directly.
  Future<void> bindServer(String serverId) async {
    final e = _enrollment;
    if (e == null) return;
    final bound = e.copyWithServer(serverId);
    _enrollment = bound;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(bound.toJson()));
    notifyListeners();
  }

  static Future<bool> _answers(String address) async {
    if (address.contains('127.0.0.1')) return false;
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 1500),
        receiveTimeout: const Duration(milliseconds: 1500),
      ),
    );
    try {
      final res = await dio.get<dynamic>('$address/System/Info/Public');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      dio.close();
    }
  }

  Future<int> _start(RemoteAccessEnrollment e, {String authKey = ''}) async {
    if (_port != null) return _port!;
    final engine = await _engine();
    if (engine == null) {
      throw const RemoteAccessException(
        'The engine is missing; turn remote access on again',
      );
    }
    final lib = engine.path;
    if (engine.downloaded &&
        e.librarySha256.isNotEmpty &&
        await _sha256(File(lib)) != e.librarySha256) {
      throw const RemoteAccessException(
        'The engine changed on disk; turn remote access on again',
      );
    }
    final stateDir = await _stateDir();
    final hostname = e.hostname;
    final routeTargets = e.routes;
    final ports = await Isolate.run(
      () => _nativeStart(
        lib: lib,
        stateDir: stateDir,
        hostname: hostname,
        authKey: authKey,
        controlUrl: e.controlUrl,
        acceptRoutes: e.acceptRoutes,
        target: e.target,
        routes: routeTargets,
      ),
    );
    final port = ports.main;
    _routePorts = ports.routes;
    _port = port;
    notifyListeners();
    return port;
  }

  static String _hostname(String deviceName) {
    final model = deviceName
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9-]+'), '-')
        .replaceAll(RegExp('^-+|-+\$'), '');
    final name = 'roxy-${model.isEmpty ? 'android' : model}';
    return name.length > 60 ? name.substring(0, 60) : name;
  }

  Future<void> _stop() async {
    final engine = await _engine();
    if (_port == null || engine == null) return;
    final lib = engine.path;
    await Isolate.run(() => _TailnetLib(lib).stop());
    _port = null;
    _routePorts = const {};
  }

  /// Leaves the tailnet and removes the engine and its state.
  Future<void> disable(String serverId) async {
    await _load();
    if (enrollmentFor(serverId) == null) return;
    final libFile = await _libFile();
    final engine = await _engine();
    if (engine != null) {
      final lib = engine.path;
      try {
        // Logging out needs the node running, so start it without a key.
        if (_port == null) await _start(_enrollment!);
        await Isolate.run(() => _TailnetLib(lib).logout());
      } catch (err) {
        debugPrint('Remote access: logout failed: $err');
      }
    }
    _port = null;
    final root = await _root();
    if (root.existsSync()) {
      if (libFile.existsSync()) await _chmod(libFile.path, '600');
      await root.delete(recursive: true);
    }
    _enrollment = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey);
    notifyListeners();
  }

  /// The engine's own report: state, addresses, whether the path to the
  /// server is direct or relayed, recent log lines.
  Future<Map<String, dynamic>> status() async {
    final engine = await _engine();
    if (engine == null || _port == null) {
      return {'running': false};
    }
    final lib = engine.path;
    return Isolate.run(() => _TailnetLib(lib).status());
  }
}

({int main, Map<String, int> routes}) _nativeStart({
  required String lib,
  required String stateDir,
  required String hostname,
  required String authKey,
  required String controlUrl,
  required bool acceptRoutes,
  required String target,
  Map<String, String> routes = const {},
}) {
  final tn = _TailnetLib(lib);
  final v = tn.apiVersion();
  if (v != _apiVersion) {
    throw RemoteAccessException(
      'Engine version $v not supported; update the plugin or app',
    );
  }
  final result = tn.start(
    stateDir: stateDir,
    hostname: hostname,
    authKey: authKey,
    controlUrl: controlUrl,
    acceptRoutes: acceptRoutes,
    timeout: const Duration(seconds: 30),
  );
  if (result['ok'] != true) {
    throw RemoteAccessException(
      'Tailscale: ${result['error'] ?? 'failed to start'}',
    );
  }
  final port = tn.forward(target, _preferredPort);
  if (port < 0) {
    final s = tn.status();
    throw RemoteAccessException('Tailscale forward: ${s['lastError']}');
  }
  // Extra home services get their own localhost ports; one that fails is
  // left off rather than failing the whole tunnel.
  final routePorts = <String, int>{};
  routes.forEach((origin, to) {
    final p = tn.forward(to, 0);
    if (p > 0) routePorts[origin] = p;
  });
  return (main: port, routes: routePorts);
}

typedef _StartC = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Int32,
  Int32,
);
typedef _StartD = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  int,
  int,
);

/// FFI bindings to native/tailnet (main.go). Opening the same path again
/// returns the already loaded library, so every isolate shares one node.
class _TailnetLib {
  _TailnetLib(String path) : _lib = DynamicLibrary.open(path);

  final DynamicLibrary _lib;

  late final _free = _lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('TnFree');

  int apiVersion() =>
      _lib.lookupFunction<Int32 Function(), int Function()>('TnApiVersion')();

  Map<String, dynamic> _json(Pointer<Utf8> p) {
    try {
      return jsonDecode(p.toDartString()) as Map<String, dynamic>;
    } finally {
      _free(p);
    }
  }

  Map<String, dynamic> start({
    required String stateDir,
    required String hostname,
    required String authKey,
    required String controlUrl,
    required bool acceptRoutes,
    required Duration timeout,
  }) {
    final fn = _lib.lookupFunction<_StartC, _StartD>('TnStart');
    return using((arena) {
      return _json(
        fn(
          stateDir.toNativeUtf8(allocator: arena),
          hostname.toNativeUtf8(allocator: arena),
          authKey.toNativeUtf8(allocator: arena),
          controlUrl.toNativeUtf8(allocator: arena),
          acceptRoutes ? 1 : 0,
          timeout.inMilliseconds,
        ),
      );
    });
  }

  int forward(String target, int preferredPort) {
    final fn = _lib
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Int32),
          int Function(Pointer<Utf8>, int)
        >('TnForward');
    return using(
      (arena) => fn(target.toNativeUtf8(allocator: arena), preferredPort),
    );
  }

  Map<String, dynamic> status() => _json(
    _lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
      'TnStatus',
    )(),
  );

  void stop() =>
      _lib.lookupFunction<Void Function(), void Function()>('TnStop')();

  Map<String, dynamic> logout() => _json(
    _lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
      'TnLogout',
    )(),
  );
}
