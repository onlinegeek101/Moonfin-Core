// server-ui: the themed Sign In page. A part of the login screen library so it
// can reuse the screen's state (the code, its polling, the fields, focus
// nodes) and change only how it's laid out: full screen on the theme's
// backdrop, a large title, a segmented Quick Connect / Password switch, the
// code big and spaced with a breathing "Waiting…", one primary capsule and
// text buttons. The hooks in login_screen.dart are marked `// server-ui`.

part of '../../ui/screens/auth/login_screen.dart';

extension _ServerUiLogin on _LoginScreenState {
  /// After a successful sign-in: leaves the check on screen a beat, then fades
  /// the page out so Home comes in on a clean frame. Nothing on stock pages.
  Future<void> _serverUiFadeToHome() async {
    if (ServerUiSignInLook.current() == null || !mounted) return;
    if (_serverUiPhase.value == 1) {
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    if (!mounted) return;
    _serverUiPhase.value = 2;
    await Future<void>.delayed(const Duration(milliseconds: 260));
  }

  Widget _serverUiBuild(ServerUiSignInLook look) {
    final l10n = AppLocalizations.of(context);
    final quickConnect = _supportsQuickConnect && _showQuickConnect;
    final qrUrl = quickConnect ? _quickConnectQrUrl : null;
    final beside = qrUrl != null && _quickConnectQrBeside;

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_supportsQuickConnect) ...[
          SignInSegmented(
            look: look,
            labels: [
              _isSilo ? l10n.siloCodeSignIn : l10n.quickConnect,
              l10n.password,
            ],
            selected: _showQuickConnect ? 0 : 1,
            focusNodes: [_qcBtnFocus, _pwBtnFocus],
            onSelected: (i) =>
                i == 0 ? _selectQuickConnect() : _selectPassword(),
          ),
          const SizedBox(height: 32),
        ],
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOutCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: quickConnect
              ? KeyedSubtree(
                  key: const ValueKey('qc'),
                  child: _serverUiQuickConnect(look, l10n, qrUrl, beside),
                )
              : KeyedSubtree(
                  key: const ValueKey('pw'),
                  child: _serverUiCredentials(look, l10n),
                ),
        ),
      ],
    );

    return SignInBackScope(
      onBack: _navigateBack,
      child: Scaffold(
        backgroundColor: look.gradient.last,
        body: SignInBackdrop(
          look: look,
          child: ValueListenableBuilder<int>(
            valueListenable: _serverUiPhase,
            builder: (context, phase, child) => AnimatedOpacity(
              opacity: phase == 2 ? 0 : 1,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeIn,
              child: child,
            ),
            child: SignInPage(
              look: look,
              title: l10n.signIn,
              subtitle: l10n.connectingToServer(_server!.name),
              maxWidth: beside ? 860 : 460,
              footer: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                height: PlatformDetection.isTV && _tvKeyboardVisible ? 280 : 0,
              ),
              child: beside
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: body),
                        const SizedBox(width: 48),
                        _buildQuickConnectQr(qrUrl),
                      ],
                    )
                  : body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _serverUiQuickConnect(
    ServerUiSignInLook look,
    AppLocalizations l10n,
    String? qrUrl,
    bool beside,
  ) {
    final code = _quickConnectCode;
    final uri = _quickConnectUri;
    final error = _errorMessage;
    return ValueListenableBuilder<int>(
      valueListenable: _serverUiPhase,
      builder: (context, phase, _) {
        final approved = phase > 0 && error == null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              !_isSilo
                  ? l10n.quickConnectInstruction
                  : uri != null
                  ? l10n.siloCodeSignInInstruction(quickConnectDisplayUri(uri))
                  : l10n.siloCodeSignInInstructionNoLink,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, height: 1.4, color: look.muted),
            ),
            const SizedBox(height: 28),
            if (error == null || code != null)
              SignInCode(
                look: look,
                code: code == null ? null : formatQuickConnectCode(code),
                approved: approved,
              ),
            if (!beside && qrUrl != null && !approved) ...[
              const SizedBox(height: 24),
              Center(child: _buildQuickConnectQr(qrUrl)),
            ],
            const SizedBox(height: 20),
            if (!approved && error == null)
              SignInWaiting(
                look: look,
                label: _quickConnectOpened
                    ? l10n.siloCodeSignInOpened
                    : l10n.waitingForAuthorization,
              ),
            if (error != null) SignInNotice(look: look, message: error),
            ..._serverUiRecovery(look, l10n),
            if (_quickConnectEnded) ...[
              const SizedBox(height: 16),
              SignInPrimaryButton(
                look: look,
                label: l10n.siloCodeSignInNewCode,
                focusNode: _newCodeFocus,
                onPressed: _startQuickConnect,
              ),
            ],
            const SizedBox(height: 20),
            Center(
              child: SignInTextButton(
                look: look,
                label: l10n.back,
                focusNode: _backFocus,
                onPressed: approved ? null : _navigateBack,
              ),
            ),
          ],
        );
      },
    );
  }

  /// The certificate fixes a failed connection can offer.
  List<Widget> _serverUiRecovery(
    ServerUiSignInLook look,
    AppLocalizations l10n,
  ) => [
    if (_untrustedCertificate) ...[
      const SizedBox(height: 16),
      SignInPrimaryButton(
        look: look,
        label: l10n.settingsAllowSelfSignedCerts,
        focusNode: _allowCertFocus,
        onPressed: _allowSelfSignedAndRetry,
      ),
    ],
    if (_clientCertificateRequired) ...[
      const SizedBox(height: 16),
      SignInPrimaryButton(
        look: look,
        label: l10n.clientCertAddButton,
        focusNode: _clientCertFocus,
        onPressed: _importClientCertAndLogin,
      ),
    ],
  ];

  Widget _serverUiField(
    ServerUiSignInLook look, {
    required TextEditingController controller,
    required FocusNode focusNode,
    required String label,
    bool obscureText = false,
    List<String> recentSuggestions = const [],
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    // The TV's own field keeps its keyboard; it takes the look's ink through
    // the screen's colour getters.
    if (PlatformDetection.isTV) {
      return _buildTextField(
        controller: controller,
        focusNode: focusNode,
        label: label,
        obscureText: obscureText,
        recentSuggestions: recentSuggestions,
        textInputAction: textInputAction,
        onSubmitted: onSubmitted,
      );
    }
    return TextField(
      controller: controller,
      focusNode: focusNode,
      obscureText: obscureText,
      textInputAction: textInputAction,
      enabled: !_isLoading,
      onSubmitted: onSubmitted,
      cursorColor: look.text,
      style: TextStyle(fontSize: 17, color: look.text),
      decoration: signInFieldDecoration(look, label),
    );
  }

  Widget _serverUiCredentials(ServerUiSignInLook look, AppLocalizations l10n) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_hasUsername) ...[
          _serverUiField(
            look,
            controller: _usernameController,
            focusNode: _usernameFocus,
            label: l10n.username,
            recentSuggestions: _recentUsernames,
            textInputAction: _hasPassword
                ? TextInputAction.next
                : TextInputAction.done,
            onSubmitted: (_) {
              (_hasPassword ? _passwordFocus : _signInFocus).requestFocus();
            },
          ),
          const SizedBox(height: 14),
        ],
        if (_hasPassword)
          _serverUiField(
            look,
            controller: _passwordController,
            focusNode: _passwordFocus,
            label: l10n.password,
            obscureText: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _login(),
          ),
        if (_errorMessage case final error?) ...[
          const SizedBox(height: 16),
          SignInNotice(look: look, message: error),
        ],
        ..._serverUiRecovery(look, l10n),
        const SizedBox(height: 28),
        SignInPrimaryButton(
          look: look,
          label: l10n.signIn,
          focusNode: _signInFocus,
          loading: _isLoading,
          onPressed: _login,
        ),
        const SizedBox(height: 12),
        Center(
          child: SignInTextButton(
            look: look,
            label: l10n.back,
            focusNode: _backFocus,
            onPressed: _navigateBack,
          ),
        ),
      ],
    );
  }
}
