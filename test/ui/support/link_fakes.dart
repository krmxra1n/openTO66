/// Bağlantı/kurulum testlerinin ortak sahteleri. Ağ/BLE/native YOK; bütün
/// değerler sentetiktir.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/ble/smart_access_providers.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/secure_key/secure_key_channel.dart';
import 'package:opento66/src/ui/offline_access.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_link.dart';

import '../../ble/support/fake_ble_transport.dart';

const kLinkVin = 'XXXSENTETIK012345';
const kLinkCode = '012345';
const kLinkAccountId = '123e4567-e89b-12d3-a456-426614174000';

class FakeSmartAccess implements SmartAccessController {
  final _states = StreamController<SmartAccessState>.broadcast();
  SmartAccessState current = SmartAccessState.idle;
  int connects = 0;

  /// Her denemede istenen cihaz kimliği.
  final deviceIds = <String?>[];

  /// Taramadan yapılan kısa deneme araca ulaşamaz.
  bool knownOutOfRange = false;
  final commands = <int>[];
  Object? connectError;

  /// Doluysa bağlantı bu tamamlanana kadar bekler.
  Completer<void>? connectGate;
  Object? commandError;
  Completer<void>? commandGate;

  void emit(SmartAccessState s) {
    current = s;
    _states.add(s);
  }

  @override
  SmartAccessState get state => current;
  @override
  Stream<SmartAccessState> get stateStream => _states.stream;

  @override
  Future<void> connectWithRetry({
    String? deviceId,
    Duration? linkTimeout,
    int maxAttempts = 3,
    List<Duration> retryDelays = const [],
  }) async {
    connects++;
    deviceIds.add(deviceId);
    if (knownOutOfRange && linkTimeout != null) {
      throw const BleTransportException('Test: menzilde değil.');
    }
    await connectGate?.future;
    if (connectError != null) throw connectError!;
    emit(SmartAccessState.ready);
  }

  @override
  Future<CommandResult> sendCommand(
    int command, {
    required CommandApproval approval,
  }) async {
    commands.add(command);
    await commandGate?.future;
    if (commandError != null) throw commandError!;
    return CommandResult(command: command, completedAt: DateTime(2026));
  }

  @override
  Future<void> disconnect() async {
    if (current != SmartAccessState.idle) emit(SmartAccessState.disconnected);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeKeys implements SecureKeyChannel {
  int generated = 0;

  @override
  Future<bool> generateKeystore(String accountId, String vin) async {
    generated++;
    return true;
  }

  @override
  Future<String> getPublicKey(String accountId, String vin) async =>
      '04${(vin == 'PhoneKey' ? '11' : '22') * 64}';

  @override
  Future<String> signMsg(Uint8List data, String accountId, String vin) async =>
      'cd' * 64;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Sunucu: normal bağlantı testlerinde mevcut sertifika, isteğe bağlı bir
/// kerelik claim hatası. İlk kurulum senaryoları `hasCertificate=false` yapar.
class FakeKeyServer {
  bool hasCertificate = true;
  bool failClaimOnce = false;
  bool offline = false;

  /// `certificateCreate` sonrasındaki kendi `certificateGet` okuması başarıyla
  /// döndükten sonra sunucuyu kes. Eşleştirme/bağlantının ağ olmadan, yeni
  /// çekilmiş sertifikanın cihazdaki kopyasıyla tamamlanabildiğini test eder.
  bool offlineAfterCreatedCertificate = false;
  final calls = <String>[];

  Future<Map<String, dynamic>?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    if (offline) {
      throw const ApiNetworkException('Test: sunucuya ulaşılamıyor.');
    }
    final name = path.split('/').last;
    calls.add(name);
    switch (name) {
      case 'ownerClaim':
        if (failClaimOnce) {
          failClaimOnce = false;
          return {'resultEnum': 'Failure', 'resultIndex': 2};
        }
        return {'resultEnum': 'Success', 'resultIndex': 0};
      case 'certificateCreate':
        hasCertificate = true;
        return {'resultEnum': 'Success', 'resultIndex': 0};
      case 'certificateGet':
        final response = hasCertificate
            ? {
                'resultEnum': 'Success',
                'resultIndex': 0,
                'certificateBase64': base64Encode(Uint8List(247)),
              }
            : {'resultEnum': 'NotFound', 'resultIndex': 4};
        if (hasCertificate &&
            offlineAfterCreatedCertificate &&
            calls.contains('certificateCreate')) {
          offlineAfterCreatedCertificate = false;
          offline = true;
        }
        return response;
      default:
        return {'resultEnum': 'Success', 'resultIndex': 0};
    }
  }

  int count(String n) => calls.where((c) => c == n).length;
}

class LinkEnv {
  final controller = FakeSmartAccess();
  final transport = FakeBleTransport();
  final keys = FakeKeys();
  final server = FakeKeyServer();
  bool? bonded = false;
  BlePermission permission = BlePermission.granted;
  Future<Uint8List> Function()? certificate;
  final secrets = InMemorySecretStore();
  late final OfflineVault vault = OfflineVault(secrets);

  List<Override> get overrides => [
    selectedVehicleProvider.overrideWith(
      (ref) => VinEntry(vin: kLinkVin, name: 'Test aracı'),
    ),
    accountIdProvider.overrideWithValue(kLinkAccountId),
    smartAccessControllerProvider.overrideWithValue(controller),
    bleTransportProvider.overrideWithValue(transport),
    secureKeyChannelProvider.overrideWithValue(keys),
    certificateServiceProvider.overrideWithValue(
      CertificateService(call: server.call),
    ),
    // Varsayılan olarak üretimdeki zinciri kullan: AppCertificateSource ->
    // OfflineVault -> certificateGet. Yalnızca belirli bir hata/ön koşul
    // simüle eden testler `certificate` stub'ını set eder.
    appCertificateProvider.overrideWith((ref) {
      final stub = certificate;
      if (stub != null) return stub;
      return () async {
        final vin = ref.read(selectedVehicleProvider)?.vin;
        final accountId = ref.read(accountIdProvider);
        if (vin == null || accountId == null) {
          throw StateError(
            'Dijital anahtar için araç seçimi ve kullanıcı kimliği gerekir.',
          );
        }
        return ref
            .read(appCertificateSourceProvider)
            .load(vin: vin, accountId: accountId);
      };
    }),
    offlineVaultProvider.overrideWithValue(vault),
    blePermissionProvider.overrideWithValue(() async => permission),
    bleBondedProvider.overrideWithValue((_) async => bonded),
    vehicleLinkTimingsProvider.overrideWithValue(
      const VehicleLinkTimings(
        pairing: Duration(milliseconds: 60),
        poll: Duration(milliseconds: 5),
        codeFallback: Duration(milliseconds: 60),
        known: Duration(milliseconds: 40),
      ),
    ),
  ];

  ProviderContainer container() {
    final c = ProviderContainer(overrides: overrides);
    addTearDown(c.dispose);
    return c;
  }
}
