// Android'de saat mesajı yalnızca gelen kutusundan alınır, bağlam native yoldan
// yazılır; iPhone ise eskisi gibi eklentiyi kullanır.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/watch/watch_inbox.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_transport.dart';
import 'package:watch_connectivity/watch_connectivity.dart';

// ignore: must_be_immutable
class _FakeConnectivity implements WatchConnectivity {
  bool paired = false;
  bool reachable = false;
  int streamReads = 0;
  final contexts = <Map<String, dynamic>>[];

  @override
  Stream<Map<String, dynamic>> get messageStream {
    streamReads++;
    return Stream.value({'type': WatchMessageType.climate.code});
  }

  @override
  Future<bool> get isSupported async => true;

  @override
  Future<bool> get isPaired async => paired;

  @override
  Future<bool> get isReachable async => reachable;

  @override
  Future<void> updateApplicationContext(Map<String, dynamic> context) async =>
      contexts.add(context);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.opento66/watch_inbox');
  const context = WatchMessage(type: WatchMessageType.signOutContext);
  late _FakeConnectivity plugin;
  late WatchInbox inbox;
  late WatchConnectivityTransport transport;
  final calls = <String>[];

  setUp(() {
    calls.clear();
    plugin = _FakeConnectivity();
    inbox = WatchInbox()..onEvent(waiting: () {}, installed: () {});
    transport = WatchConnectivityTransport(inbox: inbox, connectivity: plugin);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  void native([Object? Function()? answer]) => binding.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return answer?.call();
      });

  /// Native tarafın Dart'a yolladığı "message" olayı.
  Future<void> nativeMessage(Object? body) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('message', body)),
      (_) {},
    );
    await pumpEventQueue();
  }

  final climate = <Object?, Object?>{
    'type': WatchMessageType.climate.code,
    'climate': {'on': true, 'target': 22},
  };

  test('Android: mesaj yalnızca gelen kutusundan gelir', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final got = <WatchMessage>[];
    final sub = transport.messages.listen(got.add);
    addTearDown(sub.cancel);

    await nativeMessage(climate);

    expect(got.single.type, WatchMessageType.climate);
    expect(got.single.climate, {'on': true, 'target': 22});
    expect(plugin.streamReads, 0);
  });

  test('iOS: eklenti akışı ve bağlamı kullanılır', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    native();
    plugin.reachable = true;
    final got = <WatchMessage>[];
    final sub = transport.messages.listen(got.add);
    addTearDown(sub.cancel);

    await nativeMessage(climate);
    await transport.updateApplicationContext(context);

    expect(got, hasLength(1));
    expect(plugin.streamReads, 1);
    expect(plugin.contexts, hasLength(1));
    expect(calls, isEmpty);
    expect((await transport.getCapabilities()).paired, isFalse);
  });

  test('Android: bağlam native yoldan yazılır', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    native();
    await transport.updateApplicationContext(context);
    expect(calls, ['updateContext']);
    expect(plugin.contexts, isEmpty);
  });

  test('Android: native yol yoksa eklenti yazar', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await transport.updateApplicationContext(context);
    expect(plugin.contexts.single, context.toMap());
  });

  test(
    'Android: native yazma hatası bildirilir, ikinci yol denenmez',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      native(() => throw PlatformException(code: 'watch'));
      await expectLater(
        transport.updateApplicationContext(context),
        throwsA(isA<WatchTransportException>()),
      );
      expect(plugin.contexts, isEmpty);
    },
  );

  test('Android: eşli = eklenti eşli diyor ya da saat erişilebilir', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final (paired, reachable, expected) in [
      (false, false, false),
      (true, false, true),
      (false, true, true),
    ]) {
      plugin
        ..paired = paired
        ..reachable = reachable;
      expect((await transport.getCapabilities()).paired, expected);
    }
  });

  test('Android dosyaları: servis, sorgular, bağımlılık, kanal', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    for (final part in [
      'android:name=".WatchListenerService"',
      'com.google.android.gms.wearable.MESSAGE_RECEIVED',
      'android:scheme="wear" android:host="*"',
      'com.google.android.apps.wear.companion',
      'com.google.android.wearable.app',
      'com.samsung.android.app.watchmanager',
    ]) {
      expect(manifest.contains(part), isTrue, reason: part);
    }
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle.contains('play-services-wearable:19.0.0'), isTrue);
    expect(gradle.contains('work-runtime-ktx:2.11.2'), isTrue);
    final kotlin = File(
      'android/app/src/main/kotlin/dev/opento66/app/'
      'WatchInbox.kt',
    ).readAsStringSync();
    expect(kotlin.contains(channel.name), isTrue);
    expect(kotlin.contains('"watchWakeMain"'), isTrue);
    expect(kotlin.contains('setUrgent()'), isTrue);
  });
}
