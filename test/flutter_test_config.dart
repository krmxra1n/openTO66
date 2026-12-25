// Bütün testler uydurma API dosyasıyla çalışır (docs/api-ornek.json).

import 'dart:async';
import 'dart:io';

import 'package:opento66/src/core/api_profile.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ApiProfile.active = ApiProfile.parse(
    File('docs/api-ornek.json').readAsStringSync(),
  );
  await testMain();
}
