// server-ui: what the search screen draws for server answers. The screen keeps
// its own layout and focus model; this hands it:
//
// - row specs for the All tab (answer text, library rows, rows of titles
//   outside the library, chip rows), which the screen slots above or below
//   its stock rows and drives with its own D-pad handler;
// - the suggestion chips for the empty screen;
// - the bits of state its `// server-ui` hooks read (pending, voice, count).
//
// Library items render through the screen's own result card, so they open,
// play and long-press exactly like stock results.

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../data/models/aggregated_item.dart';
import '../../l10n/app_localizations.dart';
import '../../preference/user_preferences.dart';
import '../../ui/widgets/library_row.dart';
import '../../ui/widgets/media_card.dart';
import '../../util/focus/dpad_keys.dart';
import '../../util/platform_detection.dart';
import 'server_ui_search_actions.dart';
import 'server_ui_search_answer.dart';
import 'server_ui_search_answers.dart';
import 'server_ui_search_config.dart';
import 'server_ui_search_http.dart';

/// Draws a library item the way the screen draws its own results.
typedef ServerUiItemCardBuilder = Widget Function(
  AggregatedItem item,
  double width,
  double aspectRatio,
  FocusNode node,
  KeyEventResult Function(FocusNode, KeyEvent) onKey,
);

/// One focusable row of the answer. [length] cards, addressed by column.
class ServerUiSearchRowSpec {
  const ServerUiSearchRowSpec(this.id, this.length, this._build);

  final String id;
  final int length;
  final Widget Function(
    Key key,
    FocusNode Function(int col) node,
    KeyEventResult Function(int col, KeyEvent event) onKey,
  )
  _build;

  Widget build(
    Key key,
    FocusNode Function(int col) node,
    KeyEventResult Function(int col, KeyEvent event) onKey,
  ) => _build(key, node, onKey);
}

/// The search screen's handle on server answers. Inert without a manifest.
class ServerUiSearchUi {
  ServerUiSearchUi({String? scopedLibraryId})
    : answers = serverUiSearchAnswers(scopedLibraryId: scopedLibraryId);

  final ServerUiSearchAnswers answers;
  final _suggestionsKey = GlobalKey<_SuggestionsState>();
  TextEditingController? _text;

  /// False when the manifest turns the in-app mic off.
  bool get voice => answers.config.voice;
  bool get placeAbove => answers.config.placeAbove;
  bool get showTabs => answers.config.tabs;
  bool hides(String source) => answers.config.hideSources.contains(source);
  ServerUiSearchConfig get config => answers.config;
  bool get hasContent => answers.hasContent;
  int get cardCount => answers.cardCount;

  /// Follows the search field; answers wait for the debounce.
  void attach(TextEditingController text) {
    _text = text;
    text.addListener(_onText);
  }

  void _onText() => answers.setQuery(_text?.text ?? '');

  void submit(String q) => answers.submit(q);

  /// The label for the screen's "still searching" line while an answer loads.
  String? pendingLabel(String fallback) =>
      answers.pending ? (answers.config.title ?? fallback) : null;

  /// Moves focus onto the first suggestion chip, if any are showing.
  bool focusSuggestions() =>
      _suggestionsKey.currentState?.focusFirst() ?? false;

  void dispose() {
    _text?.removeListener(_onText);
    answers.dispose();
  }

  /// The empty screen's chips, or null to leave it blank.
  Widget? idleBody({
    required void Function(String q) search,
    required VoidCallback onExitUp,
  }) {
    if (answers.suggestions.isEmpty) return null;
    return _Suggestions(
      key: _suggestionsKey,
      chips: answers.suggestions,
      search: search,
      onExitUp: onExitUp,
    );
  }

  /// The answer as All tab rows, in the server's order.
  List<ServerUiSearchRowSpec> rowSpecs(
    BuildContext context, {
    required ServerUiItemCardBuilder itemCard,
    required void Function(String q) search,
    required Color focusColor,
    required bool cardFocusExpansion,
  }) {
    final result = answers.result;
    if (result == null) return const [];
    final kids =
        GetIt.instance.isRegistered<UserPreferences>() &&
        GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);
    void run(ServerUiSearchAction a) =>
        runServerUiSearchAction(context, a, search: search);

    final specs = <ServerUiSearchRowSpec>[];
    // Answer text rides on top of the next row, so it scrolls with it and
    // isn't a focus stop of its own unless nothing follows it.
    final texts = <ServerUiSearchAnswerText>[];
    Widget withText(List<ServerUiSearchAnswerText> header, Widget row) =>
        header.isEmpty
        ? row
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [for (final t in header) _AnswerText(t), row],
          );

    final sections = result.answer.sections;
    for (var s = 0; s < sections.length; s++) {
      final section = sections[s];
      final id = 'server-ui:$s';
      switch (section) {
        case ServerUiSearchAnswerText():
          texts.add(section);
        case ServerUiSearchRow():
          final items = result.itemsOf(section);
          final tmdb = [
            for (final t in section.tmdb)
              if (!kids || t.effectiveAction(section.action).type != 'request')
                t,
          ];
          final length = items.length + tmdb.length;
          if (length == 0) continue;
          final header = [...texts];
          texts.clear();
          final ratios = [
            for (final i in items) MediaCard.aspectRatioForType(i.type),
            for (final _ in tmdb) 2 / 3,
          ];
          double widthFor(double ar) => ar == 2 / 3 ? 108.0 : 150.0;
          final height = ratios
              .map((ar) => widthFor(ar) / ar + 56)
              .reduce((a, b) => a > b ? a : b);
          specs.add(
            ServerUiSearchRowSpec(
              id,
              length,
              (key, node, onKey) => KeyedSubtree(
                key: key,
                child: withText(
                  header,
                  LibraryRow(
                    title: section.title,
                    rowHeight: height,
                    children: [
                      for (var c = 0; c < items.length; c++)
                        itemCard(
                          items[c],
                          widthFor(ratios[c]),
                          ratios[c],
                          node(c),
                          (_, e) => onKey(c, e),
                        ),
                      for (var t = 0; t < tmdb.length; t++)
                        Builder(
                          builder: (context) {
                            final c = items.length + t;
                            final card = tmdb[t];
                            return MediaCard(
                              title: card.title,
                              subtitle: card.subtitle,
                              imageUrl: card.poster,
                              width: widthFor(2 / 3),
                              aspectRatio: 2 / 3,
                              itemType: card.mediaType == 'tv'
                                  ? 'Series'
                                  : 'Movie',
                              focusColor: focusColor,
                              cardFocusExpansion: cardFocusExpansion,
                              focusNode: node(c),
                              onKeyEvent: (_, e) => onKey(c, e),
                              onTap: () =>
                                  run(card.effectiveAction(section.action)),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        case ServerUiSearchChips():
          final header = [...texts];
          texts.clear();
          final chips = section.items;
          specs.add(
            ServerUiSearchRowSpec(
              id,
              chips.length,
              (key, node, onKey) => KeyedSubtree(
                key: key,
                child: withText(
                  header,
                  _ChipRow(
                    title: section.title,
                    children: [
                      for (var c = 0; c < chips.length; c++)
                        _Chip(
                          label: chips[c].label,
                          focusNode: node(c),
                          onKey: (e) => onKey(c, e),
                          onPressed: () => _press(chips[c], search, run),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
      }
    }
    if (texts.isNotEmpty) {
      final header = [...texts];
      specs.add(
        ServerUiSearchRowSpec(
          'server-ui:text',
          1,
          (key, node, onKey) => Focus(
            key: key,
            focusNode: node(0),
            onKeyEvent: (_, e) => onKey(0, e),
            child: Builder(
              builder: (context) => _Focusable(
                focused: Focus.of(context).hasFocus,
                child: withText(header, const SizedBox.shrink()),
              ),
            ),
          ),
        ),
      );
    }
    return specs;
  }
}

void _press(
  ServerUiSearchChip chip,
  void Function(String q) search,
  void Function(ServerUiSearchAction a) run,
) {
  final action = chip.action;
  if (action != null) {
    run(action);
  } else if (chip.q != null) {
    search(chip.q!);
  }
}

class _AnswerText extends StatelessWidget {
  const _AnswerText(this.text);

  final ServerUiSearchAnswerText text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 48, 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (text.title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  text.title!,
                  style: theme.titleLarge?.copyWith(
                    color: AppColorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Text(
              text.text,
              style: theme.bodyLarge?.copyWith(
                color: AppColorScheme.onSurface.withValues(alpha: 0.85),
                fontSize: PlatformDetection.isTV ? 18 : 15,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Focusable extends StatelessWidget {
  const _Focusable({required this.focused, required this.child});

  final bool focused;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: AppRadius.circular(12),
      border: Border.all(
        color: focused ? AppColorScheme.accent : Colors.transparent,
        width: 2,
      ),
    ),
    child: child,
  );
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Text(
              title!,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: AppColorScheme.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        SizedBox(
          height: PlatformDetection.isTV ? 64 : 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            itemCount: children.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) => children[i],
          ),
        ),
      ],
    );
  }
}

/// A pill that searches (or runs its action) when pressed.
class _Chip extends StatefulWidget {
  const _Chip({
    required this.label,
    required this.focusNode,
    required this.onPressed,
    this.onKey,
  });

  final String label;
  final FocusNode focusNode;
  final VoidCallback onPressed;

  /// Directional keys; activation is handled here.
  final KeyEventResult Function(KeyEvent event)? onKey;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_changed);
  }

  @override
  void didUpdateWidget(_Chip old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_changed);
      widget.focusNode.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final focused = widget.focusNode.hasFocus;
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: (_, event) {
        if (isActivateKey(event)) {
          widget.onPressed();
          return KeyEventResult.handled;
        }
        return widget.onKey?.call(event) ?? KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(
            horizontal: PlatformDetection.isTV ? 20 : 16,
            vertical: 8,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: focused
                ? AppColorScheme.buttonFocused
                : AppColorScheme.surfaceVariant,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            style: TextStyle(
              color: focused
                  ? AppColorScheme.onButtonFocused
                  : AppColorScheme.onSurface,
              fontSize: PlatformDetection.isTV ? 18 : 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// The chips on the empty search screen.
class _Suggestions extends StatefulWidget {
  const _Suggestions({
    super.key,
    required this.chips,
    required this.search,
    required this.onExitUp,
  });

  final List<ServerUiSearchChip> chips;
  final void Function(String q) search;
  final VoidCallback onExitUp;

  @override
  State<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<_Suggestions> {
  final List<FocusNode> _nodes = [];

  FocusNode _node(int i) {
    while (_nodes.length <= i) {
      _nodes.add(
        FocusNode(debugLabel: 'server_ui_suggestion_${_nodes.length}'),
      );
    }
    return _nodes[i];
  }

  bool focusFirst() {
    if (widget.chips.isEmpty) return false;
    final node = _node(0);
    if (!node.canRequestFocus || node.context == null) return false;
    node.requestFocus();
    return true;
  }

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  // One row on TV, moved through by index so the D-pad never wanders.
  KeyEventResult _onKey(int i, KeyEvent event) {
    if (!PlatformDetection.isTV || !event.isActionable) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key.isUpKey) {
      widget.onExitUp();
      return KeyEventResult.handled;
    }
    if (key.isDownKey) return KeyEventResult.handled;
    if (key.isRightKey) {
      if (i < widget.chips.length - 1) _focus(i + 1);
      return KeyEventResult.handled;
    }
    if (key.isLeftKey && i > 0) {
      _focus(i - 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focus(int i) {
    final node = _node(i);
    node.requestFocus();
    final ctx = node.context;
    if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void run(ServerUiSearchAction a) =>
        runServerUiSearchAction(context, a, search: widget.search);
    final chips = [
      for (var i = 0; i < widget.chips.length; i++)
        _Chip(
          label: widget.chips[i].label,
          focusNode: _node(i),
          onKey: (e) => _onKey(i, e),
          onPressed: () => _press(widget.chips[i], widget.search, run),
        ),
    ];
    final padding = PlatformDetection.useMobileUi ? 20.0 : 48.0;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(padding, 24, padding, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.suggestions,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppColorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 12),
            if (PlatformDetection.isTV)
              SizedBox(
                height: 64,
                child: ListView.separated(
                  shrinkWrap: true,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: chips.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, i) => chips[i],
                ),
              )
            else
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: chips,
              ),
          ],
        ),
      ),
    );
  }
}
