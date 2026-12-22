// server-ui: the tvOS action sheet. A "..." button's actions as one centred
// column of capsules over the blurred, dimmed page, in place of the stock
// More Actions card. Each capsule takes the theme's `button.secondary` look
// for its state (focused: the white fill with dark ink and a soft shadow),
// so it focuses like every other button. Turned on by
// `components.detail.buttons.more: "sheet"`.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../ui/widgets/overlay_sheet.dart' show showFocusRestoringDialog;
import '../theme/server_ui_style.dart';

/// One entry on the sheet.
typedef ServerUiSheetAction = ({IconData? icon, String label});

/// Shows [actions] on the sheet and answers the index picked, or null when
/// Back or a tap outside closed it.
Future<int?> serverUiShowActionSheet(
  BuildContext context, {
  String? title,
  required List<ServerUiSheetAction> actions,
}) => showFocusRestoringDialog<int>(
  context: context,
  barrierColor: Colors.transparent,
  useSafeArea: false,
  builder: (dialogContext) => ServerUiActionSheet(
    title: title,
    actions: actions,
    onPick: (index) => Navigator.of(dialogContext).pop(index),
  ),
);

class ServerUiActionSheet extends StatelessWidget {
  const ServerUiActionSheet({
    super.key,
    this.title,
    required this.actions,
    required this.onPick,
  });

  final String? title;
  final List<ServerUiSheetAction> actions;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // The page stays, blurred and dimmed, so the sheet reads over it.
        GestureDetector(
          onTap: () => Navigator.of(context).maybePop(),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: const ColoredBox(color: Color(0x8C000000)),
          ),
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Material(
              type: MaterialType.transparency,
              child: FocusTraversalGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title case final title? when title.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 20),
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    for (final (index, action) in actions.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: _SheetButton(
                          action: action,
                          autofocus: index == 0,
                          onPressed: () => onPick(index),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SheetButton extends StatefulWidget {
  const _SheetButton({
    required this.action,
    required this.autofocus,
    required this.onPressed,
  });

  final ServerUiSheetAction action;
  final bool autofocus;
  final VoidCallback onPressed;

  @override
  State<_SheetButton> createState() => _SheetButtonState();
}

class _SheetButtonState extends State<_SheetButton> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
      widget.onPressed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final style = ServerUiStyle.of(context)
        .button('secondary')
        .forState(focused: _focused);
    final fill =
        style.background ??
        (_focused ? Colors.white : Colors.white.withValues(alpha: 0.14));
    final ink =
        style.foreground ?? (_focused ? const Color(0xFF111111) : Colors.white);
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: _onKey,
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedScale(
          scale: style.scale ?? (_focused ? 1.04 : 1),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 28),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(style.radius ?? 30),
              boxShadow: [
                if (style.shadow case final shadow?)
                  shadow
                else if (_focused)
                  const BoxShadow(
                    color: Color(0x59000000),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
              ],
            ),
            child: Row(
              children: [
                if (widget.action.icon case final icon?) ...[
                  Icon(icon, color: ink, size: 26),
                  const SizedBox(width: 16),
                ],
                Expanded(
                  child: Text(
                    widget.action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
