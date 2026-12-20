import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import '../../../data/services/remote_access/remote_access_service.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/settings/clean_settings_typography.dart';
import 'settings_app_bar.dart';

/// Turns the built-in Tailscale on or off for the signed-in server. The
/// server needs the Tailscale Access plugin; everything else is one tap.
class RemoteAccessSettingsScreen extends StatefulWidget {
  const RemoteAccessSettingsScreen({super.key});

  @override
  State<RemoteAccessSettingsScreen> createState() =>
      _RemoteAccessSettingsScreenState();
}

class _RemoteAccessSettingsScreenState
    extends State<RemoteAccessSettingsScreen> {
  final _service = RemoteAccessService.instance;
  String? _step;
  String? _error;
  RemoteAccessServerInfo? _info;
  bool _infoLoaded = false;
  Map<String, dynamic>? _status;

  String? get _serverId => GetIt.instance<SessionRepository>().activeServerId;

  MediaServerClient? get _client =>
      GetIt.instance.isRegistered<MediaServerClient>()
      ? GetIt.instance<MediaServerClient>()
      : null;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    await _service.init();
    final client = _client;
    RemoteAccessServerInfo? info;
    if (client != null) {
      try {
        info = await _service.serverInfo(client);
      } catch (_) {}
    }
    final status = await _service.status();
    if (!mounted) return;
    setState(() {
      _info = info;
      _infoLoaded = true;
      _status = status;
    });
  }

  Future<void> _turnOn() async {
    final serverId = _serverId;
    final client = _client;
    if (serverId == null || client == null) return;
    setState(() {
      _error = null;
      _step = 'Starting';
    });
    try {
      await _service.enable(
        serverId: serverId,
        client: client,
        onStep: (s) {
          if (mounted) setState(() => _step = s);
        },
      );
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _step = null);
      await _refresh();
    }
  }

  Future<void> _turnOff() async {
    final serverId = _serverId;
    if (serverId == null) return;
    setState(() => _step = 'Turning off');
    try {
      await _service.disable(serverId);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _step = null);
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return RequestInitialFocus(
      child: withCleanSettingsTypography(
        context,
        Scaffold(
          appBar: buildSettingsAppBar(context, const Text('Remote access')),
          body: ListenableBuilder(
            listenable: _service,
            builder: (context, _) => _body(context),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final serverId = _serverId;
    final enrolled =
        serverId != null && _service.enrollmentFor(serverId) != null;
    final busy = _step != null;
    final info = _info;

    final String summary;
    if (!_service.supported) {
      summary = 'Built-in Tailscale is only available on Android.';
    } else if (enrolled) {
      summary = _service.activeTunnelUrl == null
          ? 'On. You are on the home network, so the app connects directly. '
                'Away from home it goes through Tailscale on its own, with no '
                'VPN needed on this device.'
          : 'On and connected through Tailscale.';
    } else if (!_infoLoaded) {
      summary = 'Checking the server...';
    } else if (info == null) {
      summary =
          'This server needs the Tailscale Access plugin before remote access '
          'can be turned on.';
    } else if (!info.configured) {
      summary = "The server's Tailscale Access plugin isn't set up yet.";
    } else if (!info.allowed) {
      summary = "This account isn't allowed to turn on remote access.";
    } else {
      summary =
          'Reach this server away from home over Tailscale, built into the '
          'app. Other VPNs on this device keep working. Turning it on '
          'downloads about 20 MB.';
    }

    final canTurnOn =
        _service.supported &&
        !enrolled &&
        info != null &&
        info.configured &&
        info.allowed;

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Text(summary),
        ),
        if (canTurnOn || enrolled)
          ListTile(
            autofocus: true,
            enabled: !busy,
            leading: Icon(enrolled ? Icons.cloud_off : Icons.vpn_lock),
            title: Text(enrolled ? 'Turn off' : 'Turn on'),
            subtitle: busy ? Text(_step!) : null,
            trailing: busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: enrolled ? _turnOff : _turnOn,
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (enrolled && _status != null && _status!['running'] == true)
          ExpansionTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Connection details'),
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  const JsonEncoder.withIndent('  ').convert(_status),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
