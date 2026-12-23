import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/linked_player/car_player_foreground.dart';
import '../../../data/services/linked_player/linked_player_controller.dart';
import '../../../data/services/linked_player/linked_player_protocol.dart';
import '../../../data/services/linked_player/linked_player_store.dart';
import '../../../data/services/linked_player/nearby_link.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/adaptive/adaptive_list_section.dart';
import '../../widgets/focus/dpad_list_tile.dart';
import '../../widgets/settings/settings_section_header.dart';

/// Settings for linked players: this phone as a player left in a car, and
/// the car players this phone can send videos to. On a TV, which has no
/// Nearby, only an opt-in to send to already paired players.
class LinkedPlayerSettingsSection extends StatelessWidget {
  const LinkedPlayerSettingsSection({super.key, required this.prefs});

  final UserPreferences prefs;

  static bool get isAvailable =>
      (PlayServicesNearbyLink.isSupported || PlatformDetection.isTV) &&
      GetIt.instance.isRegistered<LinkedPlayerStore>();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final store = GetIt.instance<LinkedPlayerStore>();
    final isPlayer = prefs.get(UserPreferences.linkedPlayerReceiverEnabled);
    final code = prefs.get(UserPreferences.linkedPlayerPairingCode);
    final name = prefs.get(UserPreferences.linkedPlayerReceiverName);
    final paired = store.paired;

    if (!PlayServicesNearbyLink.isSupported) {
      final sendFromTv = prefs.get(UserPreferences.linkedPlayerSendFromTv);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSectionHeader(l10n.linkedPlayerSection),
          adaptiveListSection(
            children: [
              DpadSwitchListTile(
                useSettingsIconShell: true,
                secondary: const Icon(Icons.directions_car),
                title: Text(l10n.linkedPlayerSendFromTv),
                subtitle: Text(l10n.linkedPlayerSendFromTvDescription),
                value: sendFromTv,
                onChanged: (v) =>
                    prefs.set(UserPreferences.linkedPlayerSendFromTv, v),
              ),
              if (sendFromTv)
                for (final player in paired)
                  DpadListTile(
                    useSettingsIconShell: true,
                    leading: const Icon(Icons.cast_connected),
                    title: Text(player.name),
                    subtitle: Text(l10n.linkedPlayerPaired),
                    trailing: IconButton(
                      tooltip: l10n.linkedPlayerForget,
                      icon: const Icon(Icons.link_off),
                      onPressed: () => store.forget(player.deviceId),
                    ),
                  ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(l10n.linkedPlayerSection),
        adaptiveListSection(
          children: [
            DpadSwitchListTile(
              useSettingsIconShell: true,
              secondary: const Icon(Icons.directions_car),
              title: Text(l10n.linkedPlayerBeAPlayer),
              subtitle: Text(l10n.linkedPlayerBeAPlayerDescription),
              value: isPlayer,
              onChanged: (v) async {
                if (v) await store.ensurePairingCode();
                await prefs.set(UserPreferences.linkedPlayerReceiverEnabled, v);
              },
            ),
            if (isPlayer) ...[
              DpadListTile(
                useSettingsIconShell: true,
                leading: const Icon(Icons.badge_outlined),
                title: Text(l10n.linkedPlayerName),
                subtitle: Text(
                  name.isEmpty ? l10n.linkedPlayerNameDefault : name,
                ),
                onTap: () => _editName(context, name),
              ),
              DpadListTile(
                useSettingsIconShell: true,
                leading: const Icon(Icons.pin_outlined),
                title: Text(l10n.linkedPlayerPairingCode),
                subtitle: Text(code),
                trailing: TextButton(
                  onPressed: store.resetPairingCode,
                  child: Text(l10n.linkedPlayerNewCode),
                ),
              ),
              const _OpenFromBackgroundTile(),
            ],
            for (final player in paired)
              DpadListTile(
                useSettingsIconShell: true,
                leading: const Icon(Icons.cast_connected),
                title: Text(player.name),
                subtitle: Text(l10n.linkedPlayerPaired),
                trailing: IconButton(
                  tooltip: l10n.linkedPlayerForget,
                  icon: const Icon(Icons.link_off),
                  onPressed: () => store.forget(player.deviceId),
                ),
              ),
            DpadListTile(
              useSettingsIconShell: true,
              leading: const Icon(Icons.add_link),
              title: Text(l10n.linkedPlayerPair),
              subtitle: Text(l10n.linkedPlayerPairDescription),
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) => const _PairDialog(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _editName(BuildContext context, String current) async {
    final controller = TextEditingController(text: current);
    final l10n = AppLocalizations.of(context);
    final value = await showAdaptiveDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.linkedPlayerName),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: l10n.linkedPlayerNameDefault),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    await prefs.set(UserPreferences.linkedPlayerReceiverName, value.trim());
  }
}

/// Finds car players nearby, takes the code shown on the one picked, and
/// saves it once the player accepts the code.
class _PairDialog extends StatefulWidget {
  const _PairDialog();

  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  final _controller = GetIt.instance<LinkedPlayerController>();
  final _code = TextEditingController();
  StreamSubscription<String>? _sub;
  String? _picked;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _sub = _controller.stateChanges.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(_controller.startDiscovery());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    final deviceId = _picked;
    if (deviceId == null) return;
    final code = normalizePairingCode(_code.text);
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _controller.ensureConnected(deviceId, code);
      await GetIt.instance<LinkedPlayerStore>().save(
        PairedLinkedPlayer(
          deviceId: deviceId,
          name: _controller.nearbyPlayers[deviceId] ?? deviceId,
          code: code,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } on LinkedPlayerUnreachable catch (e) {
      if (mounted) {
        setState(() => _error = l10n.linkedPlayerPairFailed(e.reason));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final players = _controller.nearbyPlayers;
    return AlertDialog(
      title: Text(l10n.linkedPlayerPair),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (players.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(l10n.linkedPlayerSearching)),
                  ],
                ),
              ),
            for (final MapEntry(key: id, value: name) in players.entries)
              RadioListTile<String>(
                value: id,
                groupValue: _picked,
                title: Text(name),
                onChanged: (v) => setState(() => _picked = v),
              ),
            if (_picked != null)
              TextField(
                controller: _code,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: l10n.linkedPlayerPairingCode,
                  helperText: l10n.linkedPlayerCodeHelp,
                ),
                onSubmitted: (_) => _pair(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _busy || _picked == null ? null : _pair,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.linkedPlayerPairButton),
        ),
      ],
    );
  }
}

/// Whether a video sent to this player may bring Roxy to the screen when
/// it's in the background, which Android ties to "Display over other apps".
class _OpenFromBackgroundTile extends StatefulWidget {
  const _OpenFromBackgroundTile();

  @override
  State<_OpenFromBackgroundTile> createState() =>
      _OpenFromBackgroundTileState();
}

class _OpenFromBackgroundTileState extends State<_OpenFromBackgroundTile>
    with WidgetsBindingObserver {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Android's settings page.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final allowed = await CarPlayerForeground.canOpenFromBackground();
    if (mounted) setState(() => _allowed = allowed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final allowed = _allowed;
    if (allowed == null || !PlatformDetection.isAndroid) {
      return const SizedBox.shrink();
    }
    return DpadListTile(
      useSettingsIconShell: true,
      leading: Icon(allowed ? Icons.check_circle_outline : Icons.open_in_new),
      title: Text(l10n.linkedPlayerOpenFromBackground),
      subtitle: Text(
        allowed
            ? l10n.linkedPlayerOpenFromBackgroundOn
            : l10n.linkedPlayerOpenFromBackgroundOff,
      ),
      onTap: allowed ? null : CarPlayerForeground.requestOpenFromBackground,
    );
  }
}
