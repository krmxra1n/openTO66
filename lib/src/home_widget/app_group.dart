/// iPhone'da uygulama ile widget'ının ortak alanı (App Group).
///
/// Ad sabit değildir: uygulamayı imzalayan araç kendi adını verebilir
/// (WatchBridge: `group.<uygulama kimliği>.<takım>`). İzin verilen adlar imza
/// profilinde yazar. Widget tarafındaki eşi: `SharedGroup.swift`
/// (`ios/OpenTo66Watch/Core/Sources/OpenTo66WatchCore/Support`).
library;

import 'dart:convert';
import 'dart:io';

/// Xcode ile olağan imzalamada kullanılan ad (`Runner.entitlements`).
const String kAppGroupId = 'group.dev.opento66.shared';

Future<String>? _resolved;

/// Bu kurulumda kullanılabilen ortak alanın adı.
Future<String> resolveAppGroupId() => _resolved ??= _read();

Future<String> _read() async {
  try {
    final app = File(Platform.resolvedExecutable).parent.path;
    final profile = await File('$app/embedded.mobileprovision').readAsBytes();
    return chooseAppGroupId(appGroupsInProfile(profile));
  } on Object {
    // Mağaza kurulumunda ve simülatörde profil yoktur.
    return kAppGroupId;
  }
}

String chooseAppGroupId(List<String> granted) => granted.contains(kAppGroupId)
    ? kAppGroupId
    : granted.isEmpty
    ? kAppGroupId
    : granted.first;

/// Profil imzalı bir zarftır; içindeki plist düz metin olarak durur.
List<String> appGroupsInProfile(List<int> profile) {
  final array = RegExp(
    r'<key>com\.apple\.security\.application-groups</key>\s*<array>(.*?)</array>',
    dotAll: true,
  ).firstMatch(latin1.decode(profile))?.group(1);
  return [
    for (final m in RegExp('<string>(.*?)</string>').allMatches(array ?? ''))
      m.group(1)!,
  ];
}
