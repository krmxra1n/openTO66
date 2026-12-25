// Ortak alan adı imza profilinden okunur; Swift'teki eşi FaceTests içindedir.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/home_widget/app_group.dart';

List<int> _profile(List<String>? groups) => [
  0x30, 0x82, 0xff, 0x00, // imza zarfının ikili baytları
  ...utf8.encode('''
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>Entitlements</key><dict>
<key>keychain-access-groups</key><array><string>ABCDE12345.*</string></array>
${groups == null ? '' : '<key>com.apple.security.application-groups</key>\n<array>${groups.map((g) => '\n\t<string>$g</string>').join()}\n</array>'}
</dict></dict></plist>'''),
  0x00, 0x31, 0xfe, //
];

void main() {
  const bridge = 'group.dev.opento66.app.ABCDE12345';

  test('imzalayan aracın verdiği ad kullanılır', () {
    expect(appGroupsInProfile(_profile([bridge])), [bridge]);
    expect(chooseAppGroupId([bridge]), bridge);
    expect(chooseAppGroupId([bridge, kAppGroupId]), kAppGroupId);
  });

  test('izin ya da profil yoksa olağan ad kalır', () async {
    expect(appGroupsInProfile(_profile(null)), isEmpty);
    expect(appGroupsInProfile([1, 2, 3]), isEmpty);
    expect(chooseAppGroupId([]), kAppGroupId);
    expect(await resolveAppGroupId(), kAppGroupId);
  });
}
