// The PWA's build-time addresses: the default media server and the UI
// (manifest) server proxied under the page's own origin.

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/web/roxy_web.dart';

void main() {
  final page = Uri.parse('https://box.example:8462/index.html?x=1');

  test('a path resolves against the page, without its query', () {
    expect(
      roxyWebResolveAddress('/jf', page: page),
      'https://box.example:8462/jf',
    );
    expect(
      roxyWebResolveAddress('/jf/', page: page),
      'https://box.example:8462/jf',
    );
    expect(
      roxyWebResolveAddress('./jf', page: page),
      'https://box.example:8462/jf',
    );
    expect(
      roxyWebResolveAddress('http://10.0.0.2:8096', page: page),
      'http://10.0.0.2:8096',
    );
    expect(roxyWebResolveAddress('jf.example', page: page), 'jf.example');
    expect(roxyWebResolveAddress('  ', page: page), isNull);
    expect(roxyWebResolveAddress(null, page: page), isNull);
  });

  test('the default server: ?server= wins over the build define', () {
    expect(
      roxyWebDefaultServer(page: page, define: '/jf'),
      'https://box.example:8462/jf',
    );
    expect(
      roxyWebDefaultServer(
        page: Uri.parse('https://box.example:8462/?server=/media'),
        define: '/jf',
      ),
      'https://box.example:8462/media',
    );
    expect(roxyWebDefaultServer(page: page, define: ''), isNull);
  });

  test('auto-connect happens once per page load', () {
    debugResetRoxyWebAutoConnect();
    expect(roxyWebTakeAutoConnect(), isTrue);
    expect(roxyWebTakeAutoConnect(), isFalse);
  });

  test('UI server URLs go through the page proxy, path and query kept', () {
    final server = Uri.parse('https://box.example:8462/jf/');
    final ui = Uri.parse(
      'http://192.0.2.5:8097/layout.json?userId=u&device=mobile',
    );
    expect(
      roxyWebUiUri(ui, server, page: page, proxy: '/ui').toString(),
      'https://box.example:8462/ui/layout.json?userId=u&device=mobile',
    );
    // The page's and the media server's own origins are left alone.
    final own = Uri.parse('https://box.example:8462/jf/Items');
    expect(roxyWebUiUri(own, server, page: page, proxy: '/ui'), own);
    final media = Uri.parse('http://10.0.0.2:8096/moonfin-ui/layout.json');
    expect(
      roxyWebUiUri(
        media,
        Uri.parse('http://10.0.0.2:8096/'),
        page: page,
        proxy: '/ui',
      ),
      media,
    );
    // No proxy configured: unchanged.
    expect(roxyWebUiUri(ui, server, page: page, proxy: ''), ui);
  });
}
