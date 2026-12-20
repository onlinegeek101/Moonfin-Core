import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/motion/motion_tokens.dart';

void main() {
  group('MotionTokens.fromJson', () {
    test('absent or malformed motion gives the defaults', () {
      expect(MotionTokens.fromJson(null), MotionTokens.defaults);
      expect(MotionTokens.fromJson('fast'), MotionTokens.defaults);
      expect(MotionTokens.fromJson(const {}), MotionTokens.defaults);
      expect(
        MotionTokens.fromTheme(const {'name': 'x'}),
        MotionTokens.defaults,
      );
    });

    test('defaults are calm and overshoot-free', () {
      const m = MotionTokens.defaults;
      expect(m.fast, const Duration(milliseconds: 150));
      expect(m.standard, const Duration(milliseconds: 250));
      expect(m.slow, const Duration(milliseconds: 400));
      expect(m.curve, Curves.easeOutCubic);
      expect(m.inOutCurve, Curves.easeInOutCubic);
      expect(m.focusScale, 1.06);
      expect(m.mediaBarTransition, MediaBarTransition.crossfade);
    });

    test('reads every field of a server theme', () {
      final m = MotionTokens.fromTheme(const {
        'motion': {
          'durationMs': 300,
          'curve': 'easeOutQuart',
          'focusScale': 1.1,
          'mediaBarTransition': 'slide',
        },
      });
      expect(m.standard, const Duration(milliseconds: 300));
      expect(m.fast, const Duration(milliseconds: 180));
      expect(m.slow, const Duration(milliseconds: 480));
      expect(m.curve, Curves.easeOutQuart);
      expect(m.focusScale, 1.1);
      expect(m.mediaBarTransition, MediaBarTransition.stock);
      expect(m.crossfadesMediaBar, isFalse);
    });

    test('overshooting or unknown curves fall back to the default', () {
      for (final name in [
        'easeOutBack',
        'elasticOut',
        'bounceOut',
        'nope',
        3,
      ]) {
        expect(
          MotionTokens.fromJson({'curve': name}).curve,
          Curves.easeOutCubic,
        );
      }
    });

    test('out of range values keep their defaults', () {
      final m = MotionTokens.fromJson(const {
        'durationMs': -5,
        'focusScale': 1.5,
        'mediaBarTransition': 'spin',
      });
      expect(m, MotionTokens.defaults);
      expect(
        MotionTokens.fromJson(const {'durationMs': 99999}).standard,
        MotionTokens.defaults.standard,
      );
      expect(MotionTokens.fromJson(const {'focusScale': 0.9}).focusScale, 1.06);
    });

    test('fade is an alias for crossfade', () {
      expect(
        MotionTokens.fromJson(const {'mediaBarTransition': 'fade'})
            .mediaBarTransition,
        MediaBarTransition.crossfade,
      );
    });
  });

  testWidgets('MotionScope.root follows MotionTokens.active', (tester) async {
    addTearDown(() => MotionTokens.active.value = MotionTokens.defaults);
    MotionTokens? seen;
    await tester.pumpWidget(
      MotionScope.root(
        child: Builder(
          builder: (context) {
            seen = MotionTokens.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(seen, MotionTokens.defaults);

    MotionTokens.active.value = MotionTokens.fromJson(const {
      'durationMs': 100,
    });
    await tester.pump();
    expect(seen!.standard, const Duration(milliseconds: 100));
  });
}
