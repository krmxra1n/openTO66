import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/digitalkey/certificate_dates.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/watch/watch_certificate_service.dart';
import 'package:opento66/src/watch/watch_controller.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_snapshot.dart';

import '../digitalkey/support/test_certificate.dart';
import 'support/fake_watch_transport.dart';

final _key = '04${'ab' * 64}';

class _Harness {
  _Harness({
    WatchCapabilities caps = const WatchCapabilities(
      supported: true,
      paired: true,
      reachable: true,
    ),
  }) : transport = FakeWatchTransport(capabilities: caps) {
    controller = WatchController(
      transport: transport,
      provisionCertificate: (k) async {
        provisionedKeys.add(k);
        if (certificateError != null) throw certificateError!;
        return certificateBase64;
      },
      loadSession: () async => session,
      refreshVehicleData: () async {
        refreshCalls++;
      },
      applyClimate: (r) async {
        climateRequests.add((r.on, r.target));
        return buildWatchClimate(on: r.on, pending: true, target: r.target);
      },
      loadKey: () async {
        await storage?.future;
        return storedKey;
      },
      saveKey: (record) async {
        await storage?.future;
        storedKey = record;
      },
      clock: () => now,
    );
  }

  /// Telefonda saklanan geçerlilik.
  WatchKeyRecord? storedKey;

  /// Doluysa telefonun şifreli deposu bu tamamlanana kadar yanıt vermez.
  Completer<void>? storage;
  final DateTime now = DateTime.utc(2026, 12, 25, 12);

  final FakeWatchTransport transport;
  late final WatchController controller;
  final provisionedKeys = <String>[];
  String certificateBase64 = 'Q0VSVC1TRUNSRVQ=';
  Object? certificateError;
  WatchSessionPayload? session = const WatchSessionPayload(
    accountId: 'HESAP-SENTETIK',
    jwtData: {'accessToken': 'ACCESS-SECRET', 'refreshToken': 'REFRESH-SECRET'},
    vehicleData: {'batteryPercent': 58},
    bluetooth: {'namePrefix': 'Example Car'},
  );
  int refreshCalls = 0;
  final climateRequests = <(bool, double)>[];
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('initialize: destek/eşli/erişilebilir + ilk context', () async {
    final h = _Harness();
    await h.controller.initialize();
    expect(h.controller.state.initialized, isTrue);
    expect(h.controller.state.canSendMessage, isTrue);
    expect(h.controller.state.sharePhase, WatchSharePhase.awaitingWatchKey);
    expect(h.transport.contexts, hasLength(1));
    expect(h.transport.contexts.single.type, WatchMessageType.initialContext);
    expect(h.transport.contexts.single.jwtData, isNotNull);
    expect(h.transport.contexts.single.vehicleData, {'batteryPercent': 58});
    // Saat aracı bu bilgiyle bulur; kendi kodunda yoktur.
    expect(h.transport.contexts.single.bluetooth, {
      'namePrefix': 'Example Car',
    });
    h.controller.dispose();
  });

  test('destek yoksa ilk context gönderilmez', () async {
    final h = _Harness(caps: const WatchCapabilities());
    await h.controller.initialize();
    expect(h.controller.state.capabilities.supported, isFalse);
    expect(h.controller.state.sharePhase, WatchSharePhase.idle);
    expect(h.transport.contexts, isEmpty);
    h.controller.dispose();
  });

  test('getCapabilities hatası uygulamayı çökertmez', () async {
    final h = _Harness();
    h.transport.capabilitiesError = StateError('native yok');
    await h.controller.initialize();
    expect(h.controller.state.capabilities.supported, isFalse);
    h.controller.dispose();
  });

  test('watchPublishPubKey → sertifika üret → watchCertShared', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(
      WatchMessage(
        type: WatchMessageType.watchPublishPubKey,
        pubKey: '04${'AB' * 64}',
      ),
    );
    await _flush();
    expect(h.provisionedKeys, [_key]);
    expect(h.transport.sent, hasLength(1));
    expect(h.transport.sent.single.type, WatchMessageType.watchCertShared);
    expect(h.transport.sent.single.certificateBase64, h.certificateBase64);
    // Aynı sertifika, saat geç erişilebilir olsa da teslim edilsin diye
    // uygulama context'ine de kuyruklanır.
    expect(h.transport.contexts.last.type, WatchMessageType.watchCertShared);
    expect(h.transport.contexts.last.certificateBase64, h.certificateBase64);
    expect(h.controller.state.sharePhase, WatchSharePhase.shared);
    expect(h.controller.state.busy, isFalse);
    h.controller.dispose();
  });

  test('anlık mesaj hatası kuyruklu context teslimini düşürmez', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.sendError = StateError('wc_unreachable');
    h.transport.emit(
      WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
    );
    await _flush();
    expect(h.transport.sent, isEmpty);
    expect(h.transport.contexts.last.type, WatchMessageType.watchCertShared);
    expect(h.controller.state.sharePhase, WatchSharePhase.shared);
    h.controller.dispose();
  });

  test('sonraki initialContext son geçerli sertifikayı da taşır', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(
      WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
    );
    await _flush();
    expect(h.transport.contexts.last.type, WatchMessageType.watchCertShared);

    h.transport.emit(
      const WatchMessage(type: WatchMessageType.refreshDeviceInfo),
    );
    await _flush();
    final refreshed = h.transport.contexts.last;
    expect(refreshed.type, WatchMessageType.initialContext);
    expect(refreshed.certificateBase64, h.certificateBase64);
    h.controller.dispose();
  });

  test('context de yazılamazsa sertifika paylaşımı failed olur', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport
      ..contextError = StateError('context yok')
      ..sendError = StateError('mesaj yok');
    h.transport.emit(
      WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
    );
    await _flush();
    expect(h.controller.state.sharePhase, WatchSharePhase.failed);
    expect(h.controller.state.notice, contains('gönderilemedi'));
    h.controller.dispose();
  });

  test('saat ulaşılamaz olursa sertifika bağlama yazılır', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.capabilities = const WatchCapabilities(
      supported: true,
      paired: true,
    );
    h.transport.emit(
      WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
    );
    await _flush();
    expect(h.transport.sent, isEmpty);
    expect(h.transport.contexts.last.type, WatchMessageType.watchCertShared);
    expect(h.transport.contexts.last.certificateBase64, h.certificateBase64);
    expect(h.controller.state.sharePhase, WatchSharePhase.shared);
    h.controller.dispose();
  });

  test('yinelenen istek sunucuda ikinci sertifika oluşturmaz', () async {
    final h = _Harness();
    await h.controller.initialize();
    final request = WatchMessage(
      type: WatchMessageType.watchPublishPubKey,
      pubKey: _key,
    );
    h.transport
      ..emit(request)
      ..emit(request);
    await _flush();
    expect(h.provisionedKeys, [_key]);
    h.transport.emit(request); // Yanıt yolda kayboldu; saat yeniden istedi.
    await _flush();
    expect(h.provisionedKeys, [_key]);
    expect(h.transport.sent, hasLength(2));

    await h.controller.signOut();
    h.transport.emit(request);
    await _flush();
    expect(h.provisionedKeys, [_key, _key]);
    h.controller.dispose();
  });

  test('geçersiz pubKey ile sertifika akışı başlamaz', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(
      WatchMessage(
        type: WatchMessageType.watchPublishPubKey,
        pubKey: 'bozuk-anahtar',
      ),
    );
    await _flush();
    expect(h.provisionedKeys, isEmpty);
    expect(h.transport.sent, isEmpty);
    expect(h.controller.state.sharePhase, WatchSharePhase.failed);
    h.controller.dispose();
  });

  test('sertifika hatası durumu failed yapar, ham hata yazılmaz', () async {
    final h = _Harness();
    h.certificateError = const WatchCertificateException(
      'Saat sertifikası reddedildi.',
    );
    await h.controller.initialize();
    h.transport.emit(
      WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
    );
    await _flush();
    expect(h.controller.state.sharePhase, WatchSharePhase.failed);
    expect(h.controller.state.notice, 'Saat sertifikası reddedildi.');
    expect(h.transport.sent, isEmpty);
    h.controller.dispose();
  });

  test('refreshDeviceInfo veriyi yeniler ve bağlamı tekrar yollar', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(
      const WatchMessage(type: WatchMessageType.refreshDeviceInfo),
    );
    await _flush();
    expect(h.refreshCalls, 1);
    expect(h.transport.contexts, hasLength(2));
    expect(h.transport.contexts.last.type, WatchMessageType.initialContext);
    h.controller.dispose();
  });

  group('saatteki anahtarın geçerliliği', () {
    final issued = DateTime.utc(2026, 12, 1, 9);
    final expires = DateTime.utc(2027, 12, 1, 9);
    WatchMessage refresh(Object? keyInfo) => WatchMessage(
      type: WatchMessageType.refreshDeviceInfo,
      keyInfo: keyInfo,
    );
    final reported = {
      'issuedAtMs': issued.millisecondsSinceEpoch,
      'expiresAtMs': expires.millisecondsSinceEpoch,
    };

    test('saat bildirince saklanır; anahtarı kalmayınca silinir', () async {
      final h = _Harness();
      await h.controller.initialize();
      h.transport.emit(refresh(reported));
      await _flush();
      expect(h.controller.state.key?.dates.issuedAt, issued);
      expect(h.controller.state.key?.dates.expiresAt, expires);
      expect(h.storedKey?.seenAt, h.now);
      expect(h.refreshCalls, 1, reason: 'Araç verisi yine yenilenir');

      // Bu alanı bilmeyen eski saat uygulaması kaydı silmez.
      h.transport.emit(refresh(null));
      await _flush();
      expect(h.storedKey, isNotNull);

      h.transport.emit(refresh(const <String, Object?>{}));
      await _flush();
      expect(h.controller.state.key, isNull);
      expect(h.storedKey, isNull);
      h.controller.dispose();
    });

    test(
      'paylaşılan sertifikadan okunur, telefon yeniden açılınca bilinir',
      () async {
        final h = _Harness()
          ..certificateBase64 = base64Encode(testCertificate(issued: issued));
        await h.controller.initialize();
        h.transport.emit(
          WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
        );
        await _flush();
        expect(h.controller.state.sharePhase, WatchSharePhase.shared);
        expect(h.storedKey?.dates.issuedAt, issued);
        h.controller.dispose();

        final reopened = _Harness()..storedKey = h.storedKey;
        await reopened.controller.initialize();
        expect(reopened.controller.state.key?.dates.issuedAt, issued);
        reopened.controller.dispose();
      },
    );

    test(
      'telefonun deposu yanıt vermese de sertifika ve veri akışı sürer',
      () async {
        final h = _Harness()
          ..storage = Completer<void>()
          ..storedKey = WatchKeyRecord(
            CertificateDates(issuedAt: DateTime.utc(2025), expiresAt: issued),
          )
          ..certificateBase64 = base64Encode(testCertificate(issued: issued));
        await h.controller.initialize();
        expect(h.transport.contexts, hasLength(1));

        h.transport.emit(refresh(reported));
        await _flush();
        expect(h.refreshCalls, 1);
        expect(h.transport.contexts, hasLength(2));

        h.transport.emit(
          WatchMessage(type: WatchMessageType.watchPublishPubKey, pubKey: _key),
        );
        await _flush();
        expect(h.transport.sent.single.type, WatchMessageType.watchCertShared);
        expect(h.controller.state.sharePhase, WatchSharePhase.shared);
        expect(h.controller.state.busy, isFalse);

        // Geç gelen eski kayıt, saatin bu arada bildirdiğini ezmez.
        h.storage!.complete();
        await _flush();
        expect(h.controller.state.key?.dates.issuedAt, issued);
        h.controller.dispose();
      },
    );

    test('saat verisi silinince ve çıkışta unutulur', () async {
      final h = _Harness()
        ..storedKey = WatchKeyRecord(
          CertificateDates(issuedAt: issued, expiresAt: expires),
        );
      await h.controller.initialize();
      expect(h.controller.state.key, isNotNull);
      h.transport.emit(
        const WatchMessage(type: WatchMessageType.deleteCarData),
      );
      await _flush();
      expect(h.storedKey, isNull);

      h.transport.emit(refresh(reported));
      await _flush();
      expect(h.controller.state.key, isNotNull);
      await h.controller.signOut();
      expect(h.controller.state.key, isNull);
      h.controller.dispose();
    });
  });

  test('bilinmeyen action araç komutuna çevrilmez', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(const WatchMessage(type: WatchMessageType.action1));
    await _flush();
    expect(h.transport.sent, isEmpty);
    expect(h.controller.state.notice, contains('desteklenmiyor'));
    h.controller.dispose();
  });

  test('jwt isteği güncel jwtData gönderir; erişilemezse göndermez', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(const WatchMessage(type: WatchMessageType.jwt));
    await _flush();
    expect(h.transport.sent, hasLength(1));
    expect(h.transport.sent.single.type, WatchMessageType.jwt);
    expect(h.transport.sent.single.jwtData, h.session?.jwtData);
    h.transport.capabilities = const WatchCapabilities(
      supported: true,
      paired: true,
    );
    await h.controller.refreshCapabilities(syncContext: false);
    h.transport.sent.clear();
    h.transport.emit(const WatchMessage(type: WatchMessageType.jwt));
    await _flush();
    expect(h.transport.sent, isEmpty);
    h.controller.dispose();
  });

  test('klima isteği bir kez uygulanır ve sonucu saate döner', () async {
    final h = _Harness();
    await h.controller.initialize();
    h.transport.emit(
      const WatchMessage(
        type: WatchMessageType.climate,
        climate: {'on': true, 'target': 22},
      ),
    );
    await _flush();
    expect(h.climateRequests, [(true, 22.0)]);
    expect(h.transport.sent.single.type, WatchMessageType.climate);
    expect(h.transport.sent.single.climate, {
      'on': true,
      'pending': true,
      'target': 22,
    });

    h.transport.emit(const WatchMessage(type: WatchMessageType.climate));
    await _flush();
    expect(h.climateRequests, hasLength(1));

    // Saat ekranı kapalıysa durum boşuna gönderilmez.
    h.transport.capabilities = const WatchCapabilities(
      supported: true,
      paired: true,
    );
    await h.controller.sendClimate({'target': 20});
    expect(h.transport.sent, hasLength(1));
    h.controller.dispose();
  });

  test('signOut saate context yollar; dispose aboneliği kapatır', () async {
    final h = _Harness();
    await h.controller.initialize();
    await h.controller.signOut();
    expect(h.transport.contexts.last.type, WatchMessageType.signOutContext);
    expect(h.controller.state.sharePhase, WatchSharePhase.awaitingWatchKey);
    h.controller.dispose();
    h.transport.emit(
      const WatchMessage(type: WatchMessageType.refreshDeviceInfo),
    );
    await _flush();
    expect(h.refreshCalls, 0);
  });
}
