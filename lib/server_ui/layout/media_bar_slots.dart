// server-ui: where the banner's pieces go when the server sizes it
// (`pages.<id>.mediaBar.heightFraction`).
//
// The stock TV banner fills the screen, so its logo can sit at a fixed spot
// near the top and its info card at the bottom with room between them. A
// banner the server makes shorter has no such room: the logo ran under the
// top bar, the info card rose over the logo, and the backdrop stopped in a
// hard edge above the rows. A sized banner instead:
//
// - stacks the logo directly above the info card, both anchored to the
//   bottom-start, in a box that ends below the top bar; the logo gives up
//   height first, so the two never overlap and nothing reaches the bar;
// - fades its backdrop into the page over the lower part of the banner on
//   every platform, TV included.

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../server_ui_hooks.dart';

/// Whether the active page sized the banner.
bool serverUiHeroSized() => serverUiHeroHeightFraction() != null;

/// How far up from the bottom a sized banner's backdrop fades out, or null
/// for the stock fade.
double? serverUiHeroBottomFade(double height, double rowPeek) =>
    serverUiHeroSized() ? (height * 0.45).clamp(rowPeek * 1.5, height) : null;

/// A sized banner's logo stacked on its info card ([info]), bottom-anchored
/// and left-aligned. The info card is laid out first, at its own height; the
/// logo gets what is left of [room] (the space between the top bar and the
/// peeking row), [logoMaxHeight] at most, so the two never overlap and the
/// logo never reaches the top bar. Without a sized banner, [info] as it is
/// and no logo here (it keeps its stock spot near the top).
Widget serverUiHeroStack({
  Key? key,
  required double room,
  required double logoWidth,
  required double logoMaxHeight,
  required double logoInset,
  required Widget? logo,
  required Widget info,
}) {
  if (!serverUiHeroSized() || logo == null) {
    return KeyedSubtree(key: key, child: info);
  }
  return _HeroStack(
    key: key,
    room: room,
    logoMaxHeight: logoMaxHeight,
    children: [
      Padding(
        padding: EdgeInsetsDirectional.only(start: logoInset),
        child: SizedBox(width: logoWidth, child: logo),
      ),
      info,
    ],
  );
}

const double _logoGap = 12;

/// The logo's smallest height; a smaller one reads as a smudge.
const double _logoMinHeight = 44;

class _HeroStack extends MultiChildRenderObjectWidget {
  const _HeroStack({
    super.key,
    required this.room,
    required this.logoMaxHeight,
    required super.children,
  });

  final double room;
  final double logoMaxHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeroStack(room, logoMaxHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderHeroStack r) => r
    ..room = room
    ..logoMaxHeight = logoMaxHeight;
}

class _HeroParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeroStack extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeroParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeroParentData> {
  _RenderHeroStack(this._room, this._logoMaxHeight);

  double _room;
  set room(double v) {
    if (v == _room) return;
    _room = v;
    markNeedsLayout();
  }

  double _logoMaxHeight;
  set logoMaxHeight(double v) {
    if (v == _logoMaxHeight) return;
    _logoMaxHeight = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeroParentData) {
      child.parentData = _HeroParentData();
    }
  }

  @override
  void performLayout() {
    final logo = firstChild!;
    final info = childAfter(logo)!;
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    info.layout(loose, parentUsesSize: true);
    final left = (_room - info.size.height - _logoGap).clamp(
      0.0,
      _logoMaxHeight,
    );
    // Never hidden: a banner with no title reads as broken. Short of room,
    // the logo keeps its smallest readable height and the stack reaches a
    // little higher.
    final logoHeight = left < _logoMinHeight
        ? (_logoMinHeight < _logoMaxHeight ? _logoMinHeight : _logoMaxHeight)
        : left;
    logo.layout(
      loose.copyWith(minHeight: logoHeight, maxHeight: logoHeight),
      parentUsesSize: true,
    );
    final top = logoHeight == 0 ? 0.0 : logoHeight + _logoGap;
    (logo.parentData! as _HeroParentData).offset = Offset.zero;
    (info.parentData! as _HeroParentData).offset = Offset(0, top);
    size = constraints.constrain(
      Size(
        constraints.hasBoundedWidth
            ? constraints.maxWidth
            : (info.size.width > logo.size.width
                  ? info.size.width
                  : logo.size.width),
        top + info.size.height,
      ),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final logo = firstChild!;
    if (logo.size.height > 0) {
      context.paintChild(
        logo,
        offset + (logo.parentData! as _HeroParentData).offset,
      );
    }
    final info = childAfter(logo)!;
    context.paintChild(
      info,
      offset + (info.parentData! as _HeroParentData).offset,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// The height the top bar takes from the top of the screen, so a sized
/// banner's content starts below it.
double serverUiHeroTopClearance(BuildContext context, double toolbarHeight) =>
    MediaQuery.paddingOf(context).top + toolbarHeight + 8;
