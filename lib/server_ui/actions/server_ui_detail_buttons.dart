// server-ui: draws the manifest's detail actions with the stock
// _DetailActionButton, so they focus, animate, fold under More and follow
// every detail style (classic, modern, nouveau, ...) like the stock buttons.
// A part of the detail screen library only for that private widget; what to
// show is decided in server_ui_detail.dart / detail_rules.dart. The hooks in
// detail_action_buttons.dart are marked `// server-ui`.

part of '../../ui/screens/detail/item_detail_screen.dart';

extension _ServerUiDetailButtons on DetailActionButtonsState {
  ServerUiDetailPlan _serverUiPlan(AggregatedItem? item) =>
      viewModel.isSeerrOnly
      ? ServerUiDetailPlan.empty
      : serverUiDetailPlan(item);

  /// Rebuilds the row when the manifest or a late fact (installed apps, the
  /// item's libraries or provider links) changes.
  Widget _serverUiListen(WidgetBuilder builder) => ListenableBuilder(
    listenable: serverUiDetailListenable,
    builder: (context, _) => builder(context),
  );

  /// Stock button ids the manifest hides for the open item.
  Set<String> _serverUiHidden() => _serverUiPlan(viewModel.item).hidden;

  /// The leading button: the manifest's primary action, holding Play's focus
  /// node, or stock Play.
  Widget _serverUiPrimary(
    BuildContext context,
    AggregatedItem item,
    _DetailActionButton play,
  ) {
    final lead = _serverUiPlan(item).primary;
    if (lead == null) return play;
    return _serverUiButton(
      context,
      item,
      lead,
      play,
      focusNode: play.focusNode,
      autofocus: play.autofocus,
      primary: true,
    );
  }

  /// The manifest's other buttons, right after the leading one, keyed for
  /// the row's focus bookkeeping. Stock Play comes first when an action took
  /// its slot and the manifest didn't hide it.
  Map<Object, _DetailActionButton> _serverUiRest(
    BuildContext context,
    AggregatedItem item,
    _DetailActionButton play,
  ) {
    final plan = _serverUiPlan(item);
    if (plan.actions.isEmpty) return const {};
    return {
      if (plan.primary != null && !plan.hidePlay)
        ('server-ui', 'play'): _DetailActionButton(
          label: play.label,
          icon: play.icon,
          iconBuilder: play.iconBuilder,
          onPressed: play.onPressed,
          onLongPress: play.onLongPress,
        ),
      for (final a in plan.secondary)
        ('server-ui', a.id): _serverUiButton(context, item, a, play),
    };
  }

  _DetailActionButton _serverUiButton(
    BuildContext context,
    AggregatedItem item,
    ServerUiResolvedAction action,
    _DetailActionButton play, {
    FocusNode? focusNode,
    bool autofocus = false,
    bool primary = false,
  }) {
    final isPlay = action.type == 'play';
    return _DetailActionButton(
      label: action.label ?? play.label,
      icon: isPlay && action.icon == null
          ? play.icon
          : serverUiActionIcon(action),
      isPrimary: primary || serverUiActionIsPrimary(action),
      serverUiStyle: serverUiActionStyleRef(action),
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: () => _serverUiRun(context, item, action, play),
      onLongPress: isPlay ? play.onLongPress : null,
    );
  }

  void _serverUiRun(
    BuildContext context,
    AggregatedItem item,
    ServerUiResolvedAction action,
    _DetailActionButton play,
  ) {
    switch (action.type) {
      case 'play':
        play.onPressed();
      case 'playVersion':
        // Pick the version the way the Version button does, then play once
        // the page has rebuilt with it.
        final id = action.mediaSourceId;
        widget.viewModel.pickedMediaSourceId = id;
        widget.onSelectedMediaSourceChanged(id);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !context.mounted) return;
          _play(context, item, resume: watchStateOf(item).hasProgress);
        });
      default:
        runServerUiDetailAction(context, action, item);
    }
  }

  /// The actions behind "..." on the theme's action sheet; the picked one
  /// runs once the sheet has closed and focus is back on "...".
  Future<void> _serverUiSheet(
    BuildContext context,
    List<_DetailActionButton> actions,
  ) async {
    final picked = await serverUiShowActionSheet(
      context,
      title: viewModel.item?.name,
      actions: [for (final a in actions) (icon: a.icon, label: a.label)],
    );
    if (picked == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => actions[picked].onPressed(),
    );
  }
}
