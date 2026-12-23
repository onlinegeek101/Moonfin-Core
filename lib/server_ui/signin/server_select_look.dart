// server-ui: the themed server list. A part of the server select library so
// it reuses the screen's state (saved and discovered servers, connecting,
// errors, focus nodes) and its tiles' key handling (Select to open, hold to
// remove). Saved and discovered servers become large tiles with the server's
// name; Add Server is a plain secondary row under them. The hooks in
// server_select_screen.dart are marked `// server-ui`.

part of '../../ui/screens/auth/server_select_screen.dart';

extension _ServerUiServerSelect on _ServerSelectScreenState {
  Widget _serverUiBuild(ServerUiSignInLook look) {
    final l10n = AppLocalizations.of(context);
    final servers = _serverRepo.servers;
    Widget glyph(ServerType type) => Builder(
      builder: (context) => ServerTypeIcon(
        serverType: type,
        size: 24,
        color: DefaultTextStyle.of(context).style.color,
      ),
    );

    Widget tile({
      required ServerType type,
      required String name,
      required String subtitle,
      required VoidCallback? onTap,
      VoidCallback? onLongPress,
      FocusNode? focusNode,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _FocusableTile(
        focusNode: focusNode,
        onTap: onTap,
        onLongPress: onLongPress,
        serverUiBuilder: (focused) => SignInTile(
          look: look,
          focused: focused,
          leading: (ink) => DefaultTextStyle.merge(
            style: TextStyle(color: ink),
            child: glyph(type),
          ),
          title: name,
          subtitle: subtitle,
        ),
        child: const SizedBox.shrink(),
      ),
    );

    final discovering = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SignInWaiting(look: look, label: l10n.discoveredServers),
    );

    return Scaffold(
      backgroundColor: look.gradient.last,
      body: SignInBackdrop(
        look: look,
        child: SignInPage(
          look: look,
          title: l10n.selectServer,
          maxWidth: 560,
          footer: Padding(
            padding: const EdgeInsets.only(top: 28),
            child: Text(
              l10n
                  .appVersionFooter(AppBeta.label(_deviceInfo.appVersion))
                  .replaceFirst('Moonfin', 'Roxy'), // branding, as stock
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: look.muted.withValues(alpha: 0.7),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (servers.isNotEmpty) ...[
                SignInSectionLabel(look: look, text: l10n.savedServers),
                for (var i = 0; i < servers.length; i++)
                  tile(
                    type: servers[i].serverType,
                    name: servers[i].name,
                    subtitle: servers[i].displayAddress ?? servers[i].address,
                    focusNode: i == 0 ? _firstServerFocus : null,
                    onTap: () {
                      // As stock: not while a removal is signing out.
                      if (_removingServer) return;
                      context.go(
                        '${Destinations.server}?serverId=${servers[i].id}',
                      );
                    },
                    onLongPress: () => _deleteServer(servers[i]),
                  ),
                const SizedBox(height: 12),
              ],
              if (_discoveredServers.isNotEmpty || _isDiscovering) ...[
                SignInSectionLabel(look: look, text: l10n.discoveredServers),
                for (final server in _discoveredServers)
                  tile(
                    type: server.serverType,
                    name: server.name,
                    subtitle: server.address,
                    onTap: _isConnecting
                        ? null
                        : () => _connectToDiscovered(server),
                  ),
                if (_isDiscovering && _discoveredServers.isEmpty) discovering,
                const SizedBox(height: 4),
              ],
              if (_errorMessage case final error?) ...[
                SignInNotice(look: look, message: error),
                const SizedBox(height: 12),
              ],
              if (_untrustedAddress != null) ...[
                SignInPrimaryButton(
                  look: look,
                  label: l10n.settingsAllowSelfSignedCerts,
                  onPressed: _isConnecting ? null : _allowSelfSignedAndRetry,
                ),
                const SizedBox(height: 8),
              ],
              // With nothing saved or found, adding one is the page's one
              // action, so it's the primary capsule; otherwise a quiet row.
              if (!_isWebPluginMode)
                servers.isEmpty && _discoveredServers.isEmpty
                    ? SignInPrimaryButton(
                        look: look,
                        label: l10n.addServer,
                        focusNode: _addServerFocus,
                        onPressed: _isConnecting ? null : _showAddServerDialog,
                      )
                    : Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SignInTextButton(
                          look: look,
                          icon: Icons.add_rounded,
                          label: l10n.addServer,
                          focusNode: _addServerFocus,
                          onPressed: _isConnecting
                              ? null
                              : _showAddServerDialog,
                        ),
                      ),
              if (PlatformDetection.isWeb) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SignInTextButton(
                    look: look,
                    icon: Icons.bug_report_outlined,
                    label: l10n.webDiagnostics,
                    onPressed: () => context.go(Destinations.webDiagnostics),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

extension _ServerUiTile on _FocusableTileState {
  /// The tile drawn by [_FocusableTile.serverUiBuilder]: lifts when focused,
  /// keeps the stock tile's Select and hold-to-remove handling.
  Widget _serverUiTile() {
    final lit = _focused && widget.onTap != null;
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (f) {
        if (!f) _clearSelectKeyState();
        _serverUiSetFocused(f);
      },
      onKeyEvent: _onKeyEvent,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: lit ? 1.03 : 1,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minHeight: 44),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: lit
                  ? const [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 24,
                        offset: Offset(0, 12),
                      ),
                    ]
                  : const [],
            ),
            child: widget.serverUiBuilder!(lit),
          ),
        ),
      ),
    );
  }
}
