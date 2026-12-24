import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../auth/store/authentication_store.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/models/login_state.dart';
import '../../../auth/models/server.dart';
import '../../../auth/repositories/auth_repository.dart';
import '../../../auth/repositories/server_repository.dart';
import '../../../auth/repositories/session_repository.dart';
import '../../../data/services/media_server_client_factory.dart';
import '../../../data/services/remote_access/remote_access_service.dart';
import '../../../data/services/remote_access/setup_link.dart';
import '../../navigation/destinations.dart';

/// Opened by a setup link: joins the tailnet with the link's one-time key,
/// saves the server, signs in with the link's one-time token, and lands on
/// Home. One confirm tap, nothing to type.
class RemoteSetupScreen extends StatefulWidget {
  const RemoteSetupScreen({super.key});

  @override
  State<RemoteSetupScreen> createState() => _RemoteSetupScreenState();
}

class _RemoteSetupScreenState extends State<RemoteSetupScreen> {
  RoxySetupLink? _link;
  bool _malformed = false;
  String? _step;
  String? _error;

  @override
  void initState() {
    super.initState();
    final pending = PendingSetupLink.take();
    _link = pending.link;
    _malformed = pending.link == null;
  }

  void _setStep(String s) {
    if (mounted) setState(() => _step = s);
  }

  Future<void> _run() async {
    final link = _link;
    if (link == null) return;
    setState(() {
      _error = null;
      _step = 'Connecting to home';
    });
    try {
      final factory = GetIt.instance<MediaServerClientFactory>();
      final remote = RemoteAccessService.instance;
      // A throwaway client only for its device name, so the tailnet node and
      // the server see the same name as every later request.
      final probe = factory.createStandaloneClient(
        serverId: 'setup',
        serverType: ServerType.jellyfin,
        baseUrl: link.serverBase,
      );
      final deviceInfo = probe.deviceInfo;
      probe.dispose();

      final tunnelBase = await remote.joinWithKey(
        authKey: link.authKey,
        serverUrl: link.serverBase,
        target: link.target,
        deviceName: deviceInfo.name,
        controlUrl: link.controlUrl,
        acceptRoutes: link.acceptRoutes,
      );

      _setStep('Finding the server');
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      final info = (await dio.get<dynamic>('$tunnelBase/System/Info/Public'))
          .data;
      if (info is! Map || info['Id'] is! String) {
        throw const RemoteAccessException("That isn't a Jellyfin server");
      }
      final serverId = info['Id'] as String;
      final servers = GetIt.instance<ServerRepository>();
      final existing = servers.getServer(serverId);
      final signedIn = GetIt.instance<AuthenticationStore>()
          .getUsers(serverId)
          .any((u) => u.accessToken.isNotEmpty);
      if (existing != null && signedIn) {
        // Already signed in to this server (at home, say): keep its address
        // so sessions go direct when it answers and through the tunnel when
        // it doesn't, and keep the sign-in.
        await remote.bindServer(serverId);
        _setStep('Opening');
        if (mounted) context.go(Destinations.home);
        return;
      }
      final server = Server(
        id: serverId,
        name: info['ServerName'] as String? ?? 'Home',
        // The tailnet address: it never answers directly off the tailnet, so
        // every session goes through the tunnel.
        address: link.serverBase,
        version: info['Version'] as String? ?? '',
        serverType: ServerType.jellyfin,
        dateAdded: DateTime.now(),
      );
      await GetIt.instance<ServerRepository>().saveServer(server);
      await remote.bindServer(serverId);

      final token = link.magicToken;
      if (token == null) {
        if (mounted) context.go('${Destinations.login}?serverId=$serverId');
        return;
      }

      _setStep('Signing in${link.name == null ? '' : ' as ${link.name}'}');
      final client = factory.getClient(
        serverId: serverId,
        serverType: ServerType.jellyfin,
        baseUrl: tunnelBase,
      );
      client.baseUrl = tunnelBase;
      final path = link.magicPath.replaceAll(
        '{token}',
        Uri.encodeComponent(token),
      );
      final res = await dio.post<dynamic>(
        '$tunnelBase$path',
        data: {
          'deviceId': client.deviceInfo.id,
          'deviceName': client.deviceInfo.name,
          'appName': client.deviceInfo.appName,
          'appVersion': client.deviceInfo.appVersion,
        },
        options: Options(headers: {'Accept': 'application/json'}),
      );
      final data = res.data;
      if (data is! Map<String, dynamic>) {
        throw const RemoteAccessException('The sign-in link was not accepted');
      }
      final state = await GetIt.instance<AuthRepository>().signInWithAuthResult(
        client: client,
        serverId: serverId,
        result: data,
        fallbackName: link.name ?? '',
      );
      if (state is! Authenticated) {
        throw const RemoteAccessException('The sign-in link was not accepted');
      }
      _setStep('Opening');
      await GetIt.instance<SessionRepository>().switchCurrentSession(
        serverId: state.serverId,
        userId: state.userId,
      );
      if (mounted) context.go(Destinations.home);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      _fail(
        code == 404 || code == 410 || code == 401 || code == 403
            ? 'This setup link was already used or has expired. Ask for a new one.'
            : "Couldn't reach home (${e.message ?? e.type.name}).",
      );
    } catch (e) {
      final text = '$e';
      _fail(
        text.contains('invalid key') || text.contains('expired')
            ? 'This setup link was already used or has expired. Ask for a new one.'
            : text,
      );
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _step = null;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    final busy = _step != null;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Icons.vpn_lock, size: 56, color: theme.colorScheme.primary),
                  const SizedBox(height: 16),
                  Text(
                    _malformed || link == null
                        ? "This setup link doesn't work"
                        : link.name == null
                        ? 'Set up Roxy?'
                        : 'Set up Roxy for ${link.name}?',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _malformed || link == null
                        ? 'Ask for a new setup link.'
                        : !RemoteAccessService.instance.supported ||
                              !RemoteAccessService.bundledEngine
                        ? 'This copy of Roxy can\'t connect from away. '
                              'Install Roxy from the download link first.'
                        : 'Roxy connects to home privately and signs you in. '
                              'Nothing to type.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  if (_error != null) ...[
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (busy) ...[
                    const Center(child: CircularProgressIndicator()),
                    const SizedBox(height: 12),
                    Text(_step!, textAlign: TextAlign.center),
                  ] else if (link != null &&
                      RemoteAccessService.instance.supported &&
                      RemoteAccessService.bundledEngine)
                    FilledButton(
                      autofocus: true,
                      onPressed: _run,
                      child: Text(_error == null ? 'Set up' : 'Try again'),
                    )
                  else
                    OutlinedButton(
                      autofocus: true,
                      onPressed: () => context.go(Destinations.startup),
                      child: const Text('Close'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
