// server-ui: the building blocks of the themed screens before Home. They take
// every colour and size from a [ServerUiSignInLook]; the stock pages don't use
// them.

import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/widgets/offline_aware_image.dart'
    show offlineAwareImageProvider;
import '../../util/focus/dpad_keys.dart';
import '../../util/platform_detection.dart';
import 'signin_look.dart';

const _kFocus = Duration(milliseconds: 160);
const _kEase = Curves.easeOutCubic;

/// The full-screen backdrop: the theme's gradient, the last banner art soft
/// and dimmed over it when there is one, then the page.
class SignInBackdrop extends StatelessWidget {
  const SignInBackdrop({super.key, required this.look, required this.child});

  final ServerUiSignInLook look;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final art = look.art;
    final base = look.gradient.last;
    return Material(
      color: base,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: look.gradient,
              ),
            ),
          ),
          if (art != null) ...[
            ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: look.blur,
                sigmaY: look.blur,
                tileMode: TileMode.decal,
              ),
              child: Image(
                image: offlineAwareImageProvider(art, maxWidth: 640),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
                frameBuilder: (_, child, frame, sync) => AnimatedOpacity(
                  opacity: sync || frame != null ? 1 : 0,
                  duration: const Duration(milliseconds: 400),
                  child: child,
                ),
              ),
            ),
            // The dim leans on the theme's own colour, so the art reads as a
            // tint of it rather than a grey wash.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    look.gradient.first.withValues(alpha: look.dim * 0.85),
                    base.withValues(alpha: (look.dim + 0.25).clamp(0, 1)),
                  ],
                ),
              ),
            ),
          ],
          SafeArea(child: child),
        ],
      ),
    );
  }
}

/// A page: the wordmark, a large title, a quiet subtitle, then [child], centred
/// in a column no wider than [maxWidth].
class SignInPage extends StatelessWidget {
  const SignInPage({
    super.key,
    required this.look,
    required this.title,
    this.subtitle,
    required this.child,
    this.maxWidth = 520,
    this.footer,
  });

  final ServerUiSignInLook look;
  final String title;
  final String? subtitle;
  final Widget child;
  final double maxWidth;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 56),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (look.marqueeHeight > 0) ...[
                    Image.asset(
                      'assets/images/logo_and_text.png',
                      height: look.marqueeHeight,
                    ),
                    const SizedBox(height: 20),
                  ],
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: look.titleSize,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      color: look.text,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.35,
                        color: look.muted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 28),
                  child,
                  ?footer,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Focus, press and Select handling shared by the controls: lifts when
/// focused (pass 4's look), dips on press, keeps a 44 dp target.
class SignInPressable extends StatefulWidget {
  const SignInPressable({
    super.key,
    required this.onPressed,
    required this.builder,
    this.onLongPress,
    this.focusNode,
    this.autofocus = false,
    this.lift = 1.05,
    this.radius = 999,
    this.shadow = true,
    this.semanticLabel,
  });

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final Widget Function(BuildContext context, bool focused) builder;
  final FocusNode? focusNode;
  final bool autofocus;
  final double lift;
  final double radius;
  final bool shadow;
  final String? semanticLabel;

  @override
  State<SignInPressable> createState() => _SignInPressableState();
}

class _SignInPressableState extends State<SignInPressable> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  bool get _lit => _focused || _hovered;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!event.logicalKey.isSelectKey || widget.onPressed == null) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      setState(() => _pressed = true);
    } else if (event is KeyUpEvent && _pressed) {
      setState(() => _pressed = false);
      widget.onPressed!();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final scale = _pressed ? 0.97 : (_lit && enabled ? widget.lift : 1.0);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onFocusChange: (f) => setState(() {
          _focused = f;
          if (!f) _pressed = false;
        }),
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
            onTap: widget.onPressed,
            onLongPress: widget.onLongPress,
            child: AnimatedScale(
              scale: scale,
              duration: _kFocus,
              curve: _kEase,
              child: AnimatedContainer(
                duration: _kFocus,
                curve: _kEase,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.radius),
                  boxShadow: widget.shadow && _lit && enabled
                      ? const [
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 24,
                            offset: Offset(0, 12),
                          ),
                        ]
                      : const [],
                ),
                child: AnimatedOpacity(
                  duration: _kFocus,
                  opacity: enabled ? 1 : 0.5,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: widget.builder(context, _lit && enabled),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _buttonHeight() => PlatformDetection.isTV ? 52 : 50;

/// The one filled capsule on a page.
class SignInPrimaryButton extends StatelessWidget {
  const SignInPrimaryButton({
    super.key,
    required this.look,
    required this.label,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.loading = false,
    this.expand = true,
  });

  final ServerUiSignInLook look;
  final String label;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool loading;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    return SignInPressable(
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: loading ? null : onPressed,
      semanticLabel: label,
      builder: (context, focused) => AnimatedContainer(
        duration: _kFocus,
        height: _buttonHeight(),
        width: expand ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 28),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: focused
              ? Color.lerp(look.primary, Colors.white, 0.25)
              : look.primary,
          borderRadius: BorderRadius.circular(999),
        ),
        child: loading
            ? SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: look.onPrimary,
                ),
              )
            : Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: look.onPrimary,
                ),
              ),
      ),
    );
  }
}

/// A quiet text action: plain text, filled only while focused.
class SignInTextButton extends StatelessWidget {
  const SignInTextButton({
    super.key,
    required this.look,
    required this.label,
    required this.onPressed,
    this.icon,
    this.focusNode,
    this.autofocus = false,
  });

  final ServerUiSignInLook look;
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return SignInPressable(
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: onPressed,
      semanticLabel: label,
      shadow: false,
      builder: (context, focused) {
        final ink = focused
            ? look.onPrimary
            : look.text.withValues(alpha: 0.86);
        return AnimatedContainer(
          duration: _kFocus,
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: focused ? look.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: ink),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: ink,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Two (or more) choices in one capsule; the thumb slides to the chosen one.
class SignInSegmented extends StatelessWidget {
  const SignInSegmented({
    super.key,
    required this.look,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.focusNodes,
  });

  final ServerUiSignInLook look;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final List<FocusNode>? focusNodes;

  @override
  Widget build(BuildContext context) {
    final n = labels.length;
    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: look.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 240),
            curve: _kEase,
            alignment: Alignment(n == 1 ? 0 : -1 + 2 * selected / (n - 1), 0),
            child: FractionallySizedBox(
              widthFactor: 1 / n,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: look.text.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < n; i++)
                Expanded(
                  child: SignInPressable(
                    focusNode: focusNodes?[i],
                    onPressed: () => onSelected(i),
                    semanticLabel: labels[i],
                    lift: 1.04,
                    builder: (context, focused) => AnimatedContainer(
                      duration: _kFocus,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: focused ? look.primary : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: i == selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: focused
                              ? look.onPrimary
                              : look.text.withValues(
                                  alpha: i == selected ? 1 : 0.7,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Waiting…", breathing slowly, in place of a spinner.
class SignInWaiting extends StatefulWidget {
  const SignInWaiting({super.key, required this.look, required this.label});

  final ServerUiSignInLook look;
  final String label;

  @override
  State<SignInWaiting> createState() => _SignInWaitingState();
}

class _SignInWaitingState extends State<SignInWaiting>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.4,
        end: 1,
      ).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
      child: Text(
        widget.label,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 15, color: widget.look.muted),
      ),
    );
  }
}

/// The Quick Connect code, large and widely spaced; becomes a check mark once
/// the code is approved.
class SignInCode extends StatelessWidget {
  const SignInCode({
    super.key,
    required this.look,
    required this.code,
    this.approved = false,
  });

  final ServerUiSignInLook look;

  /// Already grouped for reading; null while it's being fetched.
  final String? code;
  final bool approved;

  @override
  Widget build(BuildContext context) {
    final height = look.codeSize * 1.25;
    final Widget shown;
    if (approved) {
      shown = _Check(key: const ValueKey('check'), look: look, size: height);
    } else if (code == null) {
      shown = SizedBox(key: const ValueKey('none'), height: height);
    } else {
      shown = SizedBox(
        key: ValueKey(code),
        height: height,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            code!,
            // The space between the digit groups is bidi neutral, so pin the
            // code left to right.
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontSize: look.codeSize,
              height: 1.1,
              fontWeight: FontWeight.w600,
              letterSpacing: look.codeSpacing,
              color: look.code,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: _kEase,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1).animate(a),
          child: child,
        ),
      ),
      child: shown,
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({super.key, required this.look, required this.size});

  final ServerUiSignInLook look;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
        builder: (context, t, _) => Transform.scale(
          scale: 0.6 + 0.4 * t,
          child: Opacity(
            opacity: t.clamp(0, 1),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: look.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.check_rounded,
                size: size * 0.62,
                color: look.onPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A friendly note about what went wrong, in the theme's soft error colour.
class SignInNotice extends StatelessWidget {
  const SignInNotice({super.key, required this.look, required this.message});

  final ServerUiSignInLook look;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: look.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 20, color: look.error),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 15, height: 1.35, color: look.text),
            ),
          ),
        ],
      ),
    );
  }
}

/// A field's frame: the theme's surface, a cream fill while focused.
InputDecoration signInFieldDecoration(ServerUiSignInLook look, String label) {
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: c, width: w),
  );
  return InputDecoration(
    labelText: label,
    labelStyle: TextStyle(color: look.muted),
    floatingLabelStyle: TextStyle(color: look.text),
    filled: true,
    fillColor: look.surface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    border: border(Colors.transparent),
    enabledBorder: border(Colors.transparent),
    focusedBorder: border(look.text.withValues(alpha: 0.85), 2),
  );
}

/// A large tile for a server: its glyph, name and address.
class SignInTile extends StatelessWidget {
  const SignInTile({
    super.key,
    required this.look,
    required this.focused,
    required this.leading,
    required this.title,
    this.subtitle,
  });

  final ServerUiSignInLook look;
  final bool focused;
  final Widget Function(Color ink) leading;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final ink = focused ? look.onPrimary : look.text;
    return AnimatedContainer(
      duration: _kFocus,
      curve: _kEase,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: focused ? look.primary : look.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ink.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: leading(ink),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: ink.withValues(alpha: 0.65),
                    ),
                  ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: ink.withValues(alpha: focused ? 0.9 : 0.4),
          ),
        ],
      ),
    );
  }
}

/// A small, muted section label.
class SignInSectionLabel extends StatelessWidget {
  const SignInSectionLabel({super.key, required this.look, required this.text});

  final ServerUiSignInLook look;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 10),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
          color: look.muted,
        ),
      ),
    ),
  );
}
