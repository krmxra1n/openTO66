// Widget dokunma köprüsü: hedef ayrıştırma ve Android kanalı.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/home_widget/widget_launch.dart';
import 'package:opento66/src/notifications/notification_content.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parseWidgetTarget: yalnızca bilinen sabit anahtarlar', () {
    expect(parseWidgetTarget('charging'), NotifyTarget.charging);
    expect(parseWidgetTarget('vehicle'), NotifyTarget.vehicle);
    expect(parseWidgetTarget('settings'), isNull);
    expect(parseWidgetTarget('../x'), isNull);
    expect(parseWidgetTarget(null), isNull);
  });

  test('parseWidgetUri: iOS widget URL\'si', () {
    expect(
      parseWidgetUri(Uri.parse('opento66://open?homeWidget&target=charging')),
      NotifyTarget.charging,
    );
    expect(parseWidgetUri(Uri.parse('opento66://open?homeWidget')), isNull);
    expect(parseWidgetUri(null), isNull);
  });

  test('Android: consume bekleyen hedefi döner; kanal yoksa null', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // Kanal yok → sessizce null.
    expect(await WidgetLaunchBridge().consumeInitial(), isNull);

    messenger.setMockMethodCallHandler(
      kWidgetLaunchChannel,
      (call) async => call.method == 'consume' ? 'charging' : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(kWidgetLaunchChannel, null),
    );
    expect(await WidgetLaunchBridge().consumeInitial(), NotifyTarget.charging);
  });

  test('Android: açıkken gelen "open" çağrısı dinleyiciye iletilir', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final bridge = WidgetLaunchBridge();
    final got = <NotifyTarget>[];
    bridge.listen(got.add);
    addTearDown(bridge.dispose);
    Future<void> send(String? arg) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            kWidgetLaunchChannel.name,
            kWidgetLaunchChannel.codec.encodeMethodCall(
              MethodCall('open', arg),
            ),
            (_) {},
          );
    }

    await send('vehicle');
    await send('bilinmeyen');
    await send('charging');
    expect(got, [NotifyTarget.vehicle, NotifyTarget.charging]);
  });
}
