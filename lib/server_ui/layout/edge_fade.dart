// server-ui: `topBar.bar.fadeEdges: true` fades the top bar's ends while it
// has more tabs that way, so a bar wider than the screen reads as one that
// scrolls instead of a tab cut off at the edge. Absent: stock (no fade).

import 'package:flutter/widgets.dart';

import '../theme/server_ui_style.dart';

/// Whether the manifest asks for faded top bar ends.
bool serverUiTopBarFadesEdges() {
  final bar = ServerUiStyle.active.value.components['topBar']?['bar'];
  return bar is Map && bar['fadeEdges'] == true;
}

/// [child], a horizontal scroll view, with its ends faded while there is
/// more to scroll to that way.
class ServerUiEdgeFade extends StatefulWidget {
  const ServerUiEdgeFade({super.key, required this.child, this.extent = 28});

  final Widget child;

  /// How wide the fade is.
  final double extent;

  @override
  State<ServerUiEdgeFade> createState() => _ServerUiEdgeFadeState();
}

class _ServerUiEdgeFadeState extends State<ServerUiEdgeFade> {
  bool _start = false;
  bool _end = false;

  bool _onMetrics(ScrollMetrics m) {
    if (m.axis != Axis.horizontal) return false;
    final start = m.pixels > m.minScrollExtent + 1;
    final end = m.pixels < m.maxScrollExtent - 1;
    if (start != _start || end != _end) {
      // Metrics arrive during layout; the fade changes on the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _start = start;
          _end = end;
        });
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final child = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onMetrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
        child: widget.child,
      ),
    );
    if (!_start && !_end) return child;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final f = (widget.extent / bounds.width).clamp(0.0, 0.5);
        return LinearGradient(
          colors: [
            Color(_start ? 0x00000000 : 0xFF000000),
            const Color(0xFF000000),
            const Color(0xFF000000),
            Color(_end ? 0x00000000 : 0xFF000000),
          ],
          stops: [0, f, 1 - f, 1],
        ).createShader(bounds);
      },
      child: child,
    );
  }
}
