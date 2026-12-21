import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/web_shell/web_shell_bridge.dart';

void main() {
  group('resolveUrl', () {
    test('empty turns web UI mode off', () {
      expect(WebShellBridge.resolveUrl('  ', 'http://jf:8096'), isNull);
    });

    test('a path resolves against the server, keeping its base path', () {
      expect(
        WebShellBridge.resolveUrl(
          '/Roxy/?tv=1',
          'https://jf.lan/jellyfin/',
        ).toString(),
        'https://jf.lan/jellyfin/Roxy/?tv=1',
      );
      expect(
        WebShellBridge.resolveUrl(
          '/Roxy/',
          'http://192.168.1.2:8096',
        ).toString(),
        'http://192.168.1.2:8096/Roxy/',
      );
    });

    test('absolute http(s) URLs pass, anything else is refused', () {
      expect(
        WebShellBridge.resolveUrl(
          'https://ui.example/',
          'http://jf',
        ).toString(),
        'https://ui.example/',
      );
      expect(
        WebShellBridge.resolveUrl('javascript:alert(1)', 'http://jf'),
        isNull,
      );
      expect(
        WebShellBridge.resolveUrl('file:///sdcard/x.html', 'http://jf'),
        isNull,
      );
      expect(WebShellBridge.resolveUrl('Roxy', 'http://jf'), isNull);
    });
  });

  group('parse', () {
    test('play with a queue and options', () {
      final m = WebShellBridge.parse([
        {
          'type': 'play',
          'itemIds': ['a', 'b', 7, ''],
          'startIndex': 1,
          'startPositionTicks': 600000000,
          'audioStreamIndex': '2',
          'mediaSourceId': 'src',
        },
      ]);
      expect(m, isA<WebShellPlay>());
      final play = m! as WebShellPlay;
      expect(play.itemIds, ['a', 'b']);
      expect(play.startIndex, 1);
      expect(play.startPosition, const Duration(seconds: 60));
      expect(play.audioStreamIndex, 2);
      expect(play.subtitleStreamIndex, isNull);
      expect(play.mediaSourceId, 'src');
    });

    test('play with a single itemId, and from a JSON string', () {
      final m = WebShellBridge.parse('{"type":"play","itemId":"x"}');
      expect((m! as WebShellPlay).itemIds, ['x']);
      expect((m as WebShellPlay).startPosition, Duration.zero);
    });

    test('play without items, unknown types and junk are ignored', () {
      expect(WebShellBridge.parse({'type': 'play', 'itemIds': []}), isNull);
      expect(WebShellBridge.parse({'type': 'deleteEverything'}), isNull);
      expect(WebShellBridge.parse('not json'), isNull);
      expect(WebShellBridge.parse(42), isNull);
      expect(WebShellBridge.parse(null), isNull);
    });

    test('simple actions', () {
      for (final (type, action) in [
        ('nativeUi', WebShellAction.nativeUi),
        ('openSettings', WebShellAction.openSettings),
        ('exit', WebShellAction.exit),
        ('ready', WebShellAction.ready),
      ]) {
        final m = WebShellBridge.parse({'type': type});
        expect((m! as WebShellSimple).action, action);
      }
    });

    test('play can ask for the page to draw the controls', () {
      final m =
          WebShellBridge.parse({
                'type': 'play',
                'itemId': 'a',
                'controlsUrl': ' /Roxy/osd.html ',
              })!
              as WebShellPlay;
      expect(m.controlsUrl, '/Roxy/osd.html');
      final plain =
          WebShellBridge.parse({'type': 'play', 'itemId': 'a'})!
              as WebShellPlay;
      expect(plain.controlsUrl, isNull);
    });

    test('player commands', () {
      final seek =
          WebShellBridge.parse({
                'type': 'player',
                'cmd': 'seekBy',
                'value': -10000,
              })!
              as WebShellPlayerCommand;
      expect(seek.cmd, WebPlayerCommand.seekBy);
      expect(seek.value, -10000);
      final off =
          WebShellBridge.parse({
                'type': 'player',
                'cmd': 'subtitle',
                'value': '-1',
              })!
              as WebShellPlayerCommand;
      expect(off.value, -1);
      expect(WebShellBridge.parse({'type': 'player', 'cmd': 'rm -rf'}), isNull);
      expect(WebShellBridge.parse({'type': 'player'}), isNull);
    });
  });

  test('the host script only arms itself on the web UI or server origin', () {
    final script = WebShellBridge.hostScript(
      serverUrl: 'http://192.168.68.82:8096',
      accessToken: 'tok"en',
      userId: 'u',
      deviceId: 'd',
      platform: 'androidtv',
      webUiUrl: Uri.parse('http://192.168.68.82:8096/Roxy/'),
    );
    expect(script, contains('"http://192.168.68.82:8096"'));
    // Values are JSON encoded, so a quote in a token can't break out.
    expect(script, contains(r'"tok\"en"'));
    expect(script, contains('location.origin !=='));
  });
}
