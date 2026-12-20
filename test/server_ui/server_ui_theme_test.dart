import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';
import 'package:moonfin/server_ui/theme/server_ui_style.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/server_ui/theme/server_ui_tokens.dart';
import 'package:moonfin/server_ui/theme/server_ui_top_bar_style.dart';
import 'package:moonfin_design/moonfin_design.dart';

const _burgundy = Color(0xFF5C0E20);
const _gold = Color(0xFFD4A24C);
const _cream = Color(0xFFF8E9C4);
const _night = Color(0xFF120509);

Map<String, Object?> _exampleTheme() {
  final json =
      jsonDecode(
            File(
              'docs/server-driven-ui/example-manifest.json',
            ).readAsStringSync(),
          )
          as Map<String, Object?>;
  return json['theme']! as Map<String, Object?>;
}

void main() {
  tearDown(() => serverUiApplyTheme(null));

  group('tokens', () {
    test('parse every group of the example roxy theme', () {
      final t = ServerUiTokens.fromTheme(_exampleTheme());
      expect(t.color('background'), _night);
      expect(t.color('accent'), _gold);
      expect(t.color('text'), _cream);
      expect(t.color('burgundy'), _burgundy);
      expect(t.radius['button'], 999);
      expect(t.radius['card'], 10);
      expect(t.spacing['lg'], 24);
      expect(t.text('rowTitle')!.size, 18);
      expect(t.text('rowTitle')!.weight, FontWeight.w600);
      expect(t.focusRingColor, _gold); // "colors.accent"
      expect(t.focusRingWidth, 2);
      expect(t.focusScale, 1.05);
    });

    test('no theme, or junk, is empty with the default spacing scale', () {
      for (final theme in [null, 'x', 3, <String, Object?>{}]) {
        final t = ServerUiTokens.fromTheme(theme);
        expect(t.isEmpty, isTrue, reason: '$theme');
        expect(t.spacing['md'], 16);
      }
    });

    test('bad values are dropped one by one, not the theme', () {
      final t = ServerUiTokens.fromTheme({
        'tokens': {
          'colors': {'accent': 'red', 'surface': '#123', 'text': 42},
          'radius': {'card': -1, 'button': 8},
          'typography': {
            'title': {'size': 400, 'weight': 'heavy'},
            'body': 15,
          },
          'focus': {'ringWidth': 99, 'scale': 2},
        },
      });
      expect(t.colors.keys, ['surface']);
      expect(t.color('surface'), const Color(0xFF112233));
      expect(t.radius, {'button': 8});
      expect(t.text('title'), isNull);
      expect(t.text('body')!.size, 15);
      expect(t.focusRingWidth, isNull);
      expect(t.focusScale, isNull);
    });

    test('slice 1 shorthand still reads; tokens win', () {
      final t = ServerUiTokens.fromTheme({
        'colors': {'accent': '#E50914', 'surface': '#101014'},
        'radii': {'card': 12},
        'typeScale': {'title': 28},
        'tokens': {
          'colors': {'accent': '#D4A24C'},
        },
      });
      expect(t.color('accent'), _gold);
      expect(t.color('surface'), const Color(0xFF101014));
      expect(t.radius['card'], 12);
      expect(t.text('title')!.size, 28);
    });

    test('font weights accept numbers and names', () {
      expect(serverUiFontWeight(700), FontWeight.w700);
      expect(serverUiFontWeight('w300'), FontWeight.w300);
      expect(serverUiFontWeight('bold'), FontWeight.bold);
      expect(serverUiFontWeight(650), isNull);
    });
  });

  group('resolver', () {
    final r = ServerUiStyleResolver.fromTheme(_exampleTheme());

    test('variant over component defaults, token paths resolved', () {
      final s = r.resolve('button', variant: 'primary');
      expect(s.background, _burgundy);
      expect(s.foreground, _cream);
      expect(s.radius, 999); // from "button"
      expect(s.borderColor, _gold);
      expect(s.borderWidth, 1);
      final focused = s.forState(focused: true);
      expect(focused.background, _gold);
      expect(focused.foreground, _night);
      expect(focused.radius, 999);
    });

    test('an instance picks another variant and overrides props', () {
      final s = r.resolve(
        'button',
        variant: 'primary',
        instance: ServerUiStyleRef.parse({
          'variant': 'ghost',
          'radius': 4,
        }, overrides: {'foreground': 'colors.accent'}),
      );
      expect(s.background, const Color(0x00000000));
      expect(s.radius, 4);
      expect(s.foreground, _gold);
      expect(s.iconOnly, isTrue);
      expect(s.showsLabel(stock: true, focused: true), isFalse);
    });

    test('full variant keys work too', () {
      final s = r.resolve(
        'button',
        instance: ServerUiStyleRef.parse('button.ghost'),
      );
      expect(s.iconOnly, isTrue);
    });

    test('label visibility', () {
      final s = r.resolve('button', variant: 'secondary');
      expect(s.labelVisibility, ServerUiLabelVisibility.focused);
      expect(s.showsLabel(stock: false, focused: true), isTrue);
      expect(s.showsLabel(stock: true, focused: false), isFalse);
      expect(
        ServerUiComponentStyle.none.showsLabel(stock: true, focused: false),
        isTrue,
      );
    });

    test('padding, opacity and borders', () {
      final s = r.resolve('mediaBar', variant: 'infoCard');
      expect(s.padding, const EdgeInsets.symmetric(horizontal: 24, vertical: 16));
      expect(s.opacity, 0.55);
      expect(s.radius, 10);
      expect(s.border(), isNotNull);
      expect(r.padding([4, 8]), const EdgeInsets.symmetric(vertical: 4, horizontal: 8));
      expect(r.padding('spacing.sm'), const EdgeInsets.all(8));
    });

    test('unknown components, variants and props resolve to none', () {
      expect(r.resolve('nope').isEmpty, isTrue);
      expect(r.resolve('card', variant: 'nope').isEmpty, isTrue);
      final s = const ServerUiStyleResolver(components: {
        'button.x': {'background': 'colors.missing', 'wobble': 3, 'radius': 'big'},
      }).resolve('button', variant: 'x');
      expect(s.isEmpty, isTrue);
    });

    test('no theme resolves every call to none', () {
      expect(
        ServerUiStyleResolver.none.resolve('button', variant: 'primary'),
        ServerUiComponentStyle.none,
      );
      expect(ServerUiStyle.current.button('primary').isEmpty, isTrue);
    });

    test('row title follows the type scale, capped', () {
      serverUiApplyTheme(_exampleTheme());
      final s = ServerUiStyle.current.rowTitle();
      expect(s.text!.size, 18);
      expect(s.foreground, _cream);
      serverUiApplyTheme({
        'tokens': {
          'typography': {'rowTitle': 40},
        },
      });
      expect(ServerUiStyle.current.rowTitle().text!.size, 24);
    });

    test('a page info card lays over the theme one', () {
      final page = ServerUiMediaBar.parse({
        'overlay': 'bottomCenter',
        'infoCard': {'maxWidth': 600, 'opacity': 0.8},
      });
      expect(page.overlay, 'bottomCenter');
      final s = r.resolve('mediaBar', variant: 'infoCard', instance: page.infoCard);
      expect(s.maxWidth, 600);
      expect(s.opacity, 0.8);
      expect(s.alignment, Alignment.bottomCenter);
      expect(s.radius, 10); // from the theme
    });
  });

  group('manifest style refs', () {
    test('string, object and styleOverrides forms', () {
      expect(ServerUiStyleRef.fromInstance({'style': 'ghost'})!.variant, 'ghost');
      final ref = ServerUiStyleRef.fromInstance({
        'style': {'variant': 'ghost', 'radius': 2},
        'styleOverrides': {'radius': 3},
      })!;
      expect(ref.variant, 'ghost');
      expect(ref.overrides, {'radius': 3});
      expect(ServerUiStyleRef.fromInstance({}), isNull);
    });

    test('top bar entries and sections carry them', () {
      final m = ServerUiManifest.tryParse(
        File('docs/server-driven-ui/example-manifest.json').readAsStringSync(),
      )!;
      final home = m.topBar.firstWhere((i) => i.id == 'home');
      expect(home.style!.overrides['selected'], isA<Map>());
      expect(m.page('home')!.mediaBar.infoCard!.overrides['maxWidth'], 760);
    });
  });

  group('adapter', () {
    final base = ThemeRegistry.resolveById(ThemeRegistry.moonfinId);

    test('no tokens keeps the base spec itself', () {
      expect(identical(serverUiDeriveSpec(base, ServerUiTokens.none), base), isTrue);
    });

    test('tokens override the picked theme', () {
      final spec = serverUiDeriveSpec(
        base,
        ServerUiTokens.fromTheme(_exampleTheme()),
      );
      expect(spec.id, base.id);
      expect(spec.colors.background, _night);
      expect(spec.colors.accent, _gold);
      expect(spec.colors.onSurface, _cream);
      expect(spec.colors.buttonFocused, _cream);
      expect(spec.colors.onButtonFocused, _burgundy); // named, beats accent
      // Slots that wore the old accent follow the new one.
      expect(spec.colors.rangeProgress, _gold);
      expect(spec.colors.badgeBackground, _gold);
      expect(spec.borders.focusBorder.color, _gold);
      expect(spec.borders.focusBorder.width, 2);
      expect(spec.borders.cardRadius, BorderRadius.circular(10));
      expect(spec.cardFocusScale, 1.05);
      // Untouched fields stay.
      expect(spec.colors.recordingActive, base.colors.recordingActive);
      expect(spec.navSurface, base.navSurface);
    });

    test('ThemeRegistry overlay follows the picked theme and clears', () {
      ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
      serverUiApplyTheme(_exampleTheme());
      expect(ThemeRegistry.active.colors.background, _night);
      expect(AppColorScheme.accent, _gold);
      serverUiApplyTheme(null);
      expect(ThemeRegistry.active.colors.background, base.colors.background);
      expect(ServerUiStyle.active.value.isEmpty, isTrue);
    });

    test('a theme without tokens or components changes nothing', () {
      serverUiApplyTheme({'motion': {'durationMs': 200}});
      expect(ServerUiStyle.active.value.isEmpty, isTrue);
      expect(ThemeRegistry.active.colors.background, base.colors.background);
    });

    test('ThemeData gets the type scale, shapes and the extension', () {
      final stock = ThemeData(brightness: Brightness.dark);
      expect(identical(serverUiThemeData(stock, ServerUiStyleResolver.none), stock), isTrue);
      final r = ServerUiStyleResolver.fromTheme(_exampleTheme());
      final data = serverUiThemeData(stock, r);
      expect(data.textTheme.titleLarge!.fontSize, 28);
      expect(data.textTheme.bodyMedium!.fontSize, 15);
      expect(data.textTheme.bodySmall!.fontSize, 12);
      expect(data.colorScheme.onSurfaceVariant, const Color(0xFFC9B48F));
      expect(data.extension<ServerUiThemeExtension>()!.resolver, r);
    });

    test('focus colour: the server ring wins when set', () {
      const user = Color(0xFF00A4DC);
      expect(serverUiFocusColor(user), user);
      serverUiApplyTheme(_exampleTheme());
      expect(serverUiFocusColor(user), _gold);
    });

    testWidgets('ServerUiStyle.of reads the theme and instance scopes', (
      tester,
    ) async {
      final r = ServerUiStyleResolver.fromTheme(_exampleTheme());
      late ServerUiComponentStyle plain;
      late ServerUiComponentStyle scoped;
      await tester.pumpWidget(
        MaterialApp(
          theme: serverUiThemeData(ThemeData(), r),
          home: Column(
            children: [
              Builder(
                builder: (context) {
                  plain = ServerUiStyle.of(context).button('primary');
                  return const SizedBox();
                },
              ),
              ServerUiStyleScope(
                component: 'button',
                style: ServerUiStyleRef.parse('ghost'),
                child: Builder(
                  builder: (context) {
                    scoped = ServerUiStyle.of(context).button('primary');
                    return const SizedBox();
                  },
                ),
              ),
            ],
          ),
        ),
      );
      expect(plain.background, _burgundy);
      expect(scoped.iconOnly, isTrue);
    });
  });

  group('top bar style', () {
    ServerUiTopBarLook? look(
      Map<String, Object?> topBar, {
      Map<String, Object?>? entry,
    }) => ServerUiTopBarLook.fromResolver(
      ServerUiStyleResolver.fromTheme({
        'tokens': {
          'colors': {'accent': '#D4A24C'},
        },
        'components': {'topBar': topBar},
      }),
      instance: entry == null ? null : ServerUiStyleRef(overrides: entry),
    );

    ServerUiNavFace face(
      ServerUiTopBarLook l, {
      bool focused = false,
      bool selected = false,
    }) =>
        l.face(focused: focused, selected: selected, stockShowsLabel: focused);

    test('no topBar style keeps the stock look', () {
      expect(
        ServerUiTopBarLook.fromResolver(ServerUiStyleResolver.none),
        isNull,
      );
      final empty = face(look({})!, selected: true);
      expect(empty.background, isNull);
      expect(empty.foreground, isNull);
      expect(empty.showIcon, isTrue);
      expect(empty.showLabel, isFalse);
      expect(empty.marker, isNull);
      expect(empty.transform, isNull);
    });

    test('state blocks stack: normal, selected, focused, focusedSelected', () {
      final l = look({
        'item': {
          'normal': {'foreground': '#FF000001', 'background': '#FF000010'},
          'selected': {'foreground': '#FF000002'},
          'focused': {'foreground': '#FF000003', 'scale': 1.1},
          'focusedSelected': {'background': '#FF000004'},
        },
      })!;
      expect(face(l).foreground, const Color(0xFF000001));
      expect(face(l, selected: true).foreground, const Color(0xFF000002));
      expect(face(l, selected: true).background, const Color(0xFF000010));
      final both = face(l, focused: true, selected: true);
      expect(both.foreground, const Color(0xFF000003));
      expect(both.background, const Color(0xFF000004));
      expect(both.transform, isNotNull);
    });

    test('underline, icon colour, border, elevation and fonts', () {
      final l = look({
        'item': {
          'showIcon': false,
          'showLabel': true,
          'gap': 4,
          'padding': [0, 20],
          'radius': 6,
          'fontSize': 18,
          'fontWeight': 700,
          'selected': {
            'foreground': '#FFFFFFFF',
            'iconColor': 'colors.accent',
            'border': {'color': '#FF00FF00', 'width': 2},
            'underline': {'height': 3, 'color': 'colors.accent', 'inset': 14},
            'elevation': 6,
          },
        },
      })!;
      final f = face(l, selected: true);
      expect(f.showLabel, isTrue);
      expect(f.showIcon, isFalse);
      expect(f.iconColor, const Color(0xFFD4A24C));
      expect(f.marker, isA<UnderlineTabIndicator>());
      expect(f.border, isNotNull);
      expect(f.shadows, isNotEmpty);
      expect(f.gap, 4);
      expect(f.padding, const EdgeInsets.symmetric(horizontal: 20));
      expect(f.radius, 6);
      expect(f.fontSize, 18);
      expect(f.weight, FontWeight.w700);
      expect(face(l).marker, isNull);
      // The icon follows the foreground unless told otherwise.
      final plain = look({
        'item': {
          'normal': {'foreground': '#FF123456'},
        },
      })!;
      expect(face(plain).iconColor, const Color(0xFF123456));
    });

    test('bar: background, radius, padding, blur, alignment', () {
      final l = look({
        'bar': {
          'background': '#33FFFFFF',
          'radius': 20,
          'padding': [4, 8],
          'blur': 12,
          'alignment': 'center',
        },
      })!;
      expect(l.bar.background, const Color(0x33FFFFFF));
      expect(l.bar.radius, 20);
      expect(
        l.bar.padding,
        const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      );
      expect(l.bar.blur, 12);
      expect(l.bar.alignment, Alignment.center);
      expect(
        look({
          'bar': {'alignment': 'diagonal'},
        })!.bar.alignment,
        isNull,
      );
    });

    test('an entry never loses both icon and label', () {
      final l = look({
        'item': {'showIcon': false, 'showLabel': false},
      })!;
      expect(face(l).showIcon, isTrue);
      expect(face(l).showLabel, isFalse);
    });

    test("an entry's own style is an item block over the bar's", () {
      final l = look(
        {
          'item': {
            'selected': {'foreground': '#FF000001', 'background': '#FF000002'},
          },
        },
        entry: {
          'selected': {'foreground': '#FF0000FF'},
        },
      )!;
      final f = face(l, selected: true);
      expect(f.foreground, const Color(0xFF0000FF));
      expect(f.background, const Color(0xFF000002));
      // With no theme topBar, the entry's style alone still applies.
      final alone = ServerUiTopBarLook.fromResolver(
        ServerUiStyleResolver.none,
        instance: const ServerUiStyleRef(
          overrides: {
            'selected': {'foreground': '#FF0000FF'},
          },
        ),
      )!;
      expect(face(alone, selected: true).foreground, const Color(0xFF0000FF));
    });

    test('preset is a deprecated alias for the example blocks', () {
      final fire = look({'preset': 'fireTv'})!;
      expect(fire.bar.background!.a, 0);
      final selected = face(fire, selected: true);
      expect(selected.showLabel, isTrue);
      expect(selected.showIcon, isFalse);
      expect(selected.weight, FontWeight.w700);
      expect(selected.marker, isA<UnderlineTabIndicator>());
      expect(face(fire, focused: true).foreground, const Color(0xFFFFFFFF));

      final apple = look({'preset': 'appleTv'})!;
      expect(apple.bar.alignment, Alignment.center);
      final focused = face(apple, focused: true);
      expect(focused.background, const Color(0xFFFFFFFF));
      expect(focused.transform, isNotNull);

      // The server's own props win over the preset's.
      final tuned = look({
        'preset': 'fireTv',
        'item': {'showIcon': true},
      })!;
      expect(face(tuned).showIcon, isTrue);
      // An unknown preset is just ignored.
      expect(face(look({'preset': 'nope'})!).background, isNull);
    });

    test('the example manifest presets match the alias', () {
      final example = jsonDecode(
        File('docs/server-driven-ui/example-manifest.json').readAsStringSync(),
      ) as Map<String, Object?>;
      final components =
          (example['theme']! as Map)['components']! as Map<String, Object?>;
      for (final name in ServerUiTopBarLook.presets.keys) {
        expect(
          components['topBar.$name'],
          ServerUiTopBarLook.presets[name],
          reason: name,
        );
      }
    });
  });
}
