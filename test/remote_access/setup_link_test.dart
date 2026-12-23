import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/remote_access/setup_link.dart';

void main() {
  const hosts = {'roxy-holonet.pages.dev'};

  test('parses an https setup link from the fragment', () {
    final link = RoxySetupLink.parse(
      Uri.parse(
        'https://roxy-holonet.pages.dev/join#v=1&k=tskey-auth-abc'
        '&u=http%3A%2F%2F100.90.31.76%3A8462&m=tok123&n=Pop',
      ),
      hosts: hosts,
    )!;
    expect(link.authKey, 'tskey-auth-abc');
    expect(link.serverBase, 'http://100.90.31.76:8462');
    expect(link.target, '100.90.31.76:8462');
    expect(link.magicToken, 'tok123');
    expect(link.magicPath, '/m/{token}');
    expect(link.name, 'Pop');
    expect(link.acceptRoutes, isFalse);
  });

  test('roxy://join works with a query too, and keeps a path', () {
    final link = RoxySetupLink.parse(
      Uri.parse(
        'roxy://join?k=key&u=https%3A%2F%2Fscarif.example.ts.net%2Fjf'
        '&mp=%2Fapi%2Fmagic%2F%7Btoken%7D&m=t&ar=1',
      ),
      hosts: hosts,
    )!;
    expect(link.serverBase, 'https://scarif.example.ts.net/jf');
    expect(link.target, 'scarif.example.ts.net:443');
    expect(link.magicPath, '/api/magic/{token}');
    expect(link.acceptRoutes, isTrue);
  });

  test('rejects other hosts, missing keys and unknown versions', () {
    Uri u(String s) => Uri.parse(s);
    expect(
      RoxySetupLink.isSetupLink(u('https://evil.example/join#k=a'), hosts: hosts),
      isFalse,
    );
    expect(
      RoxySetupLink.parse(u('https://roxy-holonet.pages.dev/join#u=http://x:1'), hosts: hosts),
      isNull,
    );
    expect(
      RoxySetupLink.parse(u('https://roxy-holonet.pages.dev/join#v=2&k=a&u=http://x:1'), hosts: hosts),
      isNull,
    );
    expect(
      RoxySetupLink.parse(u('https://roxy-holonet.pages.dev/join#k=a&u=ftp://x'), hosts: hosts),
      isNull,
    );
    expect(
      RoxySetupLink.isSetupLink(u('https://roxy-holonet.pages.dev/joinx'), hosts: hosts),
      isFalse,
    );
  });
}
