import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/oauth_browser.dart';

class _SystemBrowser implements AuthBrowser {
  int calls = 0;

  @override
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme}) async {
    calls++;
    return Uri.parse('superapp://example/callback?code=system');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final url = Uri.parse('https://example.test/auth?state=s');
  late _SystemBrowser system;
  late List<MethodCall> calls;

  void native(Future<Object?>? Function(MethodCall)? handler) =>
      messenger.setMockMethodCallHandler(
        PlatformAuthBrowser.channel,
        handler == null
            ? null
            : (call) {
                calls.add(call);
                return handler(call);
              },
      );

  setUp(() {
    system = _SystemBrowser();
    calls = [];
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() {
    native(null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('eski iOS: uygulama içi pencere kullanılır', () async {
    native(
      (c) async => c.method == 'isNeeded'
          ? true
          : 'superapp://example/callback?code=legacy&state=s',
    );
    final result = await PlatformAuthBrowser(system: system).authorize(url);
    expect(result.queryParameters, {'code': 'legacy', 'state': 's'});
    expect(calls.last.arguments, {
      'url': url.toString(),
      // API dosyasındaki şema (docs/api-ornek.json).
      'callbackScheme': 'superapp',
    });
    expect(system.calls, 0);
  });

  test('eski iOS: vazgeçme iptal sayılır, sistem penceresi açılmaz', () async {
    native((c) async {
      if (c.method == 'isNeeded') return true;
      throw PlatformException(code: 'CANCELED');
    });
    await expectLater(
      PlatformAuthBrowser(system: system).authorize(url),
      throwsA(isA<AuthCancelledException>()),
    );
    expect(system.calls, 0);
  });

  test(
    'yeni iOS, eksik eklenti ve Android sistem penceresini kullanır',
    () async {
      final browser = PlatformAuthBrowser(system: system);
      native((_) async => false);
      await browser.authorize(url);
      expect(calls.map((c) => c.method), ['isNeeded']);

      native(null);
      await browser.authorize(url);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      calls.clear();
      native((_) async => true);
      await browser.authorize(url);
      expect(calls, isEmpty);
      expect(system.calls, 3);
    },
  );
}
