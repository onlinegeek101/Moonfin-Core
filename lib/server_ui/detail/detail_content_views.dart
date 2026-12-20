// server-ui: the client's drawings of the details page's own section types,
// `text` and `facts`. Rows reuse each style's stock row widget, so they
// look and move like the page's other rows. Both take focus, so a remote
// can stop on them and the page scrolls them into view; Up and Down hand
// focus back to the page's own chain.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';

import 'detail_content_loader.dart';

typedef ServerUiFocusMove = KeyEventResult Function();

/// Keeps a focused section on screen and passes Up/Down to the page.
class _SectionFocus extends StatefulWidget {
  const _SectionFocus({
    required this.focusNode,
    required this.child,
    this.onUp,
    this.onDown,
  });

  final FocusNode? focusNode;
  final ServerUiFocusMove? onUp;
  final ServerUiFocusMove? onDown;
  final Widget Function(bool focused) child;

  @override
  State<_SectionFocus> createState() => _SectionFocusState();
}

class _SectionFocusState extends State<_SectionFocus> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: widget.focusNode,
    onFocusChange: (focused) {
      setState(() => _focused = focused);
      if (focused) {
        Scrollable.ensureVisible(
          context,
          alignment: 0.3,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    },
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        return widget.onUp?.call() ?? KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        return widget.onDown?.call() ?? KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: widget.child(_focused),
  );
}

BoxDecoration _panel(bool focused) => BoxDecoration(
  color: Colors.white.withValues(alpha: focused ? 0.12 : 0.06),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(
    color: Colors.white.withValues(alpha: focused ? 0.5 : 0),
    width: 1.5,
  ),
);

/// A server `text` section: a heading and a paragraph.
class ServerUiDetailTextView extends StatelessWidget {
  const ServerUiDetailTextView({
    super.key,
    required this.block,
    this.focusNode,
    this.onUp,
    this.onDown,
    this.titleStyle,
  });

  final ServerUiDetailTextBlock block;
  final FocusNode? focusNode;
  final ServerUiFocusMove? onUp;
  final ServerUiFocusMove? onDown;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = block.title;
    return _SectionFocus(
      focusNode: focusNode,
      onUp: onUp,
      onDown: onDown,
      child: (focused) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null && title.isNotEmpty) ...[
            Text(
              title,
              style:
                  titleStyle ??
                  theme.textTheme.titleLarge?.copyWith(
                    color: AppColorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
          ],
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.all(16),
            decoration: _panel(focused),
            child: Text(
              block.body,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: Colors.white.withValues(alpha: 0.85),
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A server `facts` section: label/value chips.
class ServerUiDetailFactsView extends StatelessWidget {
  const ServerUiDetailFactsView({
    super.key,
    required this.block,
    this.focusNode,
    this.onUp,
    this.onDown,
    this.titleStyle,
  });

  final ServerUiDetailFactsBlock block;
  final FocusNode? focusNode;
  final ServerUiFocusMove? onUp;
  final ServerUiFocusMove? onDown;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = block.title;
    return _SectionFocus(
      focusNode: focusNode,
      onUp: onUp,
      onDown: onDown,
      child: (focused) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null && title.isNotEmpty) ...[
            Text(
              title,
              style:
                  titleStyle ??
                  theme.textTheme.titleLarge?.copyWith(
                    color: AppColorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final fact in block.facts)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: _panel(focused),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${fact.label}  ',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                          ),
                        ),
                        TextSpan(
                          text: fact.value,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
