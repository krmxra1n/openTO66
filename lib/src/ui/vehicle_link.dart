/// Araca tek dokunuşla bağlanma: izin → arama → eşleştirme → güvenli bağlantı.
///
/// KURAL (DEĞİŞMEZ): Araç eşleştirmesinde şasi numarasının son 6 hanesi
/// zorunludur. Telefon araçla eşleşmemişse kod ekranda gösterilir
/// ([VehicleLinkPhase.pairing]) ve eşleşme TAMAMLANMADAN bağlantı aşamasına
/// geçilmez. Bu adım atlanamaz.
///
/// iPhone eşleşmeyi uygulamaya bildirmez. Kod orada kurulumda ve ilk
/// bağlantıda gösterilir; araca bir kez bağlanıldıktan sonra gösterilmez.
/// Eşleşme telefondan silinmişse telefon kodu ister ve kod yeniden açılır.
///
/// BLE protokolü burada değişmez; el sıkışma `SmartAccessController`'dadır.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart'
    show BleStatus, FlutterReactiveBle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../ble/ble.dart';
import '../ble/smart_access_providers.dart';
import '../cloud/api_client.dart';
import '../core/api_profile.dart';
import '../digitalkey/app_certificate_loader.dart';
import '../offline/offline_vault.dart';
import 'car_pose.dart';
import 'offline_access.dart';
import 'ui_providers.dart';

/// Eşleştirme kodu: şasi numarasının son 6 hanesi (yoksa null).
String? pairingCodeOf(String? vin) {
  final v = vin?.trim() ?? '';
  return v.length < 6 ? null : v.substring(v.length - 6).toUpperCase();
}

enum VehicleLinkPhase {
  idle,
  searching,

  /// Telefonun Bluetooth eşleştirme penceresine kodun girilmesi bekleniyor.
  pairing,

  /// Eşleşme tamam; güvenli bağlantı kuruluyor.
  connecting,
  connected,
  failed,
}

@immutable
class VehicleLinkState {
  const VehicleLinkState({
    this.phase = VehicleLinkPhase.idle,
    this.error,
    this.needsSetup = false,
  });

  final VehicleLinkPhase phase;

  /// Kullanıcıya gösterilecek sade hata metni ([VehicleLinkPhase.failed]).
  final String? error;

  /// Bağlanmak için önce dijital anahtar kurulmalı.
  final bool needsSetup;

  bool get busy =>
      phase == VehicleLinkPhase.searching ||
      phase == VehicleLinkPhase.pairing ||
      phase == VehicleLinkPhase.connecting;

  bool get connected => phase == VehicleLinkPhase.connected;
}

/// Bluetooth izin isteği sonucu.
enum BlePermission { granted, denied, permanentlyDenied, bluetoothOff }

const MethodChannel iosBluetoothChannel = MethodChannel(
  'dev.opento66/bluetooth',
);

/// iOS'ta tek bir Bluetooth izni vardır. `bluetoothScan`/`bluetoothConnect`
/// yalnızca Android'e aittir; iOS'ta istenirse pencere açılmadan "kalıcı
/// reddedildi" döner. İzin bu yüzden native olarak istenir.
Future<BlePermission> requestIosBlePermission() async {
  final answer = await iosBluetoothChannel.invokeMethod<String>('request');
  return switch (answer) {
    'granted' => BlePermission.granted,
    'off' => BlePermission.bluetoothOff,
    'denied' => BlePermission.permanentlyDenied,
    _ => BlePermission.denied,
  };
}

/// BLE kütüphanesinin kendi yöneticisi hazır olmadan başlatılan taramayı iOS
/// sessizce yok sayar; kısa süre hazır olması beklenir.
Future<void> _waitUntilIosBleReady() async {
  try {
    await FlutterReactiveBle().statusStream
        .firstWhere((s) => s == BleStatus.ready)
        .timeout(const Duration(seconds: 5));
  } on TimeoutException {
    // Tarama yine denenir; sonuç yoksa kendi zaman aşımı mesajını verir.
  }
}

/// Bluetooth izinlerini ister (testlerde override edilir).
final blePermissionProvider = Provider<Future<BlePermission> Function()>(
  (ref) => () async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final result = await requestIosBlePermission();
      if (result == BlePermission.granted) await _waitUntilIosBleReady();
      return result;
    }
    final statuses = await <Permission>[
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      // Yalnızca Android 10/11 taraması için (manifestte maxSdk=30).
      Permission.locationWhenInUse,
    ].request();
    final needed = [
      statuses[Permission.bluetoothScan],
      statuses[Permission.bluetoothConnect],
    ];
    if (needed.every((s) => s?.isGranted ?? false)) {
      return BlePermission.granted;
    }
    return needed.any((s) => s?.isPermanentlyDenied ?? false)
        ? BlePermission.permanentlyDenied
        : BlePermission.denied;
  },
);

/// Telefon bu cihazla eşleşmiş mi? `null` → platform bilgi vermiyor (iOS);
/// bu durumda eşleşme, bağlantının başarıyla kurulmasıyla kanıtlanır ve
/// sonraki bağlantılar için saklanır.
final bleBondedProvider = Provider<Future<bool?> Function(String deviceName)>(
  (ref) => (name) async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    return ref.read(secureKeyChannelProvider).isBondedDevice(name);
  },
);

/// Süreler (testlerde kısaltılır).
@immutable
class VehicleLinkTimings {
  const VehicleLinkTimings({
    this.scan = const Duration(seconds: 20),
    this.connect = const Duration(seconds: 45),
    this.pairing = const Duration(seconds: 90),
    this.poll = const Duration(seconds: 1),
    this.codeFallback = const Duration(seconds: 15),
    this.known = const Duration(seconds: 5),
  });

  final Duration scan;
  final Duration connect;

  /// Kodun telefondaki eşleştirme penceresine girilmesi için tanınan süre.
  final Duration pairing;
  final Duration poll;

  /// Eşleşmiş sayılan araçta bağlantı bu kadar ilerlemezse telefon kod
  /// istiyor olabilir; kod gösterilir.
  final Duration codeFallback;

  /// Bilinen araca taramadan bağlanmak için tanınan süre.
  final Duration known;
}

final vehicleLinkTimingsProvider = Provider<VehicleLinkTimings>(
  (ref) => const VehicleLinkTimings(),
);

/// Son bağlantının süresi (dokunuştan ya da kendiliğinden başlamasından sonra).
@immutable
class LinkTime {
  const LinkTime({required this.reach, required this.verify});

  /// Aracın Bluetooth'una ulaşma.
  final Duration reach;

  /// Aracın ve telefonun birbirini doğrulaması.
  final Duration verify;

  Duration get total => reach + verify;
}

final lastLinkTimeProvider = StateProvider<LinkTime?>((ref) {
  ref.watch(selectedVehicleProvider.select((v) => v?.vin));
  return null;
});

final vehicleLinkProvider =
    StateNotifierProvider<VehicleLinkController, VehicleLinkState>((ref) {
      // Araç değişince eski aracın bağlantı durumu taşınmaz.
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      return VehicleLinkController(ref);
    });

class _LinkFailure implements Exception {
  const _LinkFailure(this.message, {this.outOfRange = false});
  final String message;

  /// Araç yakında değil: yaklaşınca yeniden denemek işe yarar.
  final bool outOfRange;
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class VehicleLinkController extends StateNotifier<VehicleLinkState> {
  VehicleLinkController(this._ref) : super(const VehicleLinkState()) {
    final controller = _ref.read(smartAccessControllerProvider);
    if (_isUp(controller.state)) {
      state = const VehicleLinkState(phase: VehicleLinkPhase.connected);
    }
    _sub = controller.stateStream.listen(_onControllerState);
  }

  final Ref _ref;
  StreamSubscription<SmartAccessState>? _sub;
  int _epoch = 0;
  int _cancels = 0;
  Future<bool>? _running;

  /// Denemenin gerçek aşaması; [_quiet] iken ekrana yansımayabilir.
  VehicleLinkPhase _phase = VehicleLinkPhase.idle;

  /// Süren denemeyi kullanıcı başlatmadı: arama ve hata ekranda gösterilmez.
  bool _quiet = false;

  /// Kullanıcı bağlantıyı kesti ya da yeniden denemek sonucu değiştirmez.
  /// Uygulama yeniden açılana kadar kendiliğinden bağlanılmaz.
  bool _autoPaused = false;

  /// Kod gösterilmeden bağlanılıyor (araç daha önce eşleşti).
  bool _codeSkipped = false;
  Timer? _codeTimer;

  final Stopwatch _elapsed = Stopwatch();

  /// Bu denemede araca ulaşılana kadar geçen süre; ulaşılmadıysa `null`.
  Duration? _reachedAfter;

  PairedCar? _known;
  bool _knownRead = false;

  static bool _isUp(SmartAccessState s) =>
      s == SmartAccessState.ready || s == SmartAccessState.commandInFlight;

  /// Araca ulaşıldı, güvenli bağlantı henüz tamamlanmadı. Telefon eşleştirme
  /// kodunu bu aşamalarda ister.
  static bool _isSettling(SmartAccessState s) =>
      s == SmartAccessState.discovering ||
      s == SmartAccessState.negotiatingMtu ||
      s == SmartAccessState.subscribing ||
      s == SmartAccessState.handshaking;

  void _onControllerState(SmartAccessState s) {
    if (!mounted) return;
    _codeTimer?.cancel();
    if (_running != null && _isSettling(s)) {
      if (_reachedAfter == null) {
        _reachedAfter = _elapsed.elapsed;
        if (_phase == VehicleLinkPhase.searching) {
          _set(VehicleLinkPhase.connecting);
        } else {
          _set(_phase);
        }
      }
      if (_codeSkipped) {
        _codeTimer = Timer(
          _ref.read(vehicleLinkTimingsProvider).codeFallback,
          _showSkippedCode,
        );
      }
    }
    // Bağlantı kesilince aracın gerçek durumu bilinmez: görsel sıfırlanır.
    if (s == SmartAccessState.disconnected || s == SmartAccessState.failed) {
      _ref.read(carPoseProvider.notifier).reset();
      if (state.connected) {
        state = const VehicleLinkState(
          phase: VehicleLinkPhase.failed,
          error: 'Araçla bağlantı kesildi. Aracın yakınında yeniden bağlanın.',
        );
      }
    }
  }

  void _showSkippedCode() {
    if (_codeSkipped && _phase == VehicleLinkPhase.connecting) {
      _set(VehicleLinkPhase.pairing);
    }
  }

  /// Telefonun eşleştirme penceresi açılınca uygulama etkinliğini yitirir:
  /// eşleşme silinmiş demektir, kod hemen gösterilir.
  void onAppInactive() {
    if (_isSettling(_ref.read(smartAccessControllerProvider).state)) {
      _showSkippedCode();
    }
  }

  /// Tek dokunuş. Sürerken yapılan çağrılar aynı denemeye katılır; ikinci bir
  /// bağlantı başlatılmaz. [setup] kurulumdur: kod her durumda gösterilir.
  Future<bool> connect({bool setup = false}) async {
    _autoPaused = false;
    final quiet = _quiet ? _running : null;
    if (quiet != null) {
      // Kendiliğinden başlamış denemeye katılınır; o sonuç vermezse baştan
      // denenir, çünkü süresinin çoğu dokunuştan önce geçmiş olabilir.
      _quiet = false;
      _set(_phase);
      final cancels = _cancels;
      if (await quiet) return true;
      if (!mounted || cancels != _cancels) return false;
    }
    return _start(setup: setup);
  }

  /// Ana ekran açıkken kendiliğinden bağlanır; araca komut göndermez. Yalnızca
  /// bu telefonun daha önce bağlandığı araçta çalışır: eşleştirme başlatmaz.
  /// Adı bilinmeyen araç, yakındaki başka bir araçtan ayırt edilemez.
  Future<void> connectQuietly() async {
    bool idle() =>
        mounted &&
        !_autoPaused &&
        _running == null &&
        !_isUp(_ref.read(smartAccessControllerProvider).state);
    if (!idle() || (await _knownCar())?.name == null || !idle()) return;
    _quiet = true;
    await _start();
  }

  /// Uygulama yeniden açıldı: kendiliğinden bağlanma yeniden serbest.
  void allowQuiet() => _autoPaused = false;

  /// Uygulama arka plana geçti. Kullanılmayan bağlantı aracı meşgul etmesin;
  /// uygulama açılınca yeniden kurulur.
  Future<void> release() async {
    final controller = _ref.read(smartAccessControllerProvider);
    if (_running != null || controller.state != SmartAccessState.ready) return;
    state = const VehicleLinkState();
    await _quietly(controller.disconnect);
  }

  Future<bool> _start({bool setup = false}) =>
      _running ??= _connect(setup).whenComplete(() {
        _running = null;
        _quiet = false;
      });

  Future<bool> _connect(bool setup) async {
    final controller = _ref.read(smartAccessControllerProvider);
    if (_isUp(controller.state)) {
      _set(VehicleLinkPhase.connected);
      return true;
    }
    final epoch = ++_epoch;
    final transport = _ref.read(bleTransportProvider);
    final timings = _ref.read(vehicleLinkTimingsProvider);
    final isBonded = _ref.read(bleBondedProvider);
    _reachedAfter = null;
    _elapsed
      ..reset()
      ..start();
    try {
      if (ApiProfile.active?.bluetooth == null) {
        throw const _LinkFailure(ApiFeatureMissingException.message);
      }
      _set(VehicleLinkPhase.searching);
      await _ensurePermission();
      _check(epoch);
      final known = await _knownCar();
      _check(epoch);

      // iPhone'da bilinen araca taramadan bağlanılır.
      final knownId = setup ? null : known?.deviceId;
      if (knownId != null && await isBonded(known?.name ?? '') == null) {
        _check(epoch);
        await _ref.read(appCertificateProvider)?.call();
        _check(epoch);
        if (await _connectKnown(controller, knownId, timings)) {
          _check(epoch);
          _finish();
          return true;
        }
        _check(epoch);
        _reachedAfter = null;
        _set(VehicleLinkPhase.searching);
      }

      final found = await _find(transport, known, timings);
      _check(epoch);

      final bonded = await isBonded(found.name);
      _check(epoch);
      // Anahtar yoksa ya da telefona hiç inmemişse boşuna eşleştirme ve
      // bağlantı denemesi yapılmaz. Telefondaysa internet beklenmez.
      await _ref.read(appCertificateProvider)?.call();
      _check(epoch);
      if (bonded == false) {
        if (_quiet) throw const _LinkFailure('Telefon araçla eşleşmemiş.');
        _set(VehicleLinkPhase.pairing);
        await _pair(found, epoch, transport, isBonded, timings);
      }
      final showCode = bonded == null && (setup || known == null);
      _set(showCode ? VehicleLinkPhase.pairing : VehicleLinkPhase.connecting);

      _codeSkipped = bonded == null && !showCode;
      try {
        await controller.connectWithRetry(deviceId: found.deviceId);
      } finally {
        _codeSkipped = false;
        _codeTimer?.cancel();
      }
      _check(epoch);
      _remember(PairedCar(deviceId: found.deviceId, name: found.name));
      _finish(timed: bonded != false && !showCode);
      return true;
    } on _Cancelled {
      return false;
    } catch (e) {
      // Kendiliğinden denemede menzil kenarındaki kopma sertifikaya sayılmaz.
      if (e is HandshakeException && !(_quiet && e.retryable)) {
        _reportCertificate(worked: false);
      }
      if (!mounted || epoch != _epoch) return false;
      await _quietly(transport.disconnect);
      if (!mounted || epoch != _epoch) return false;
      if (_quiet) {
        _autoPaused = !(e is _LinkFailure
            ? e.outOfRange
            : e is BleProtocolException && e.retryable);
        // Bozuk eşleşmeyi yalnızca kullanıcı düzeltebilir; sessizce geçilmez.
        if (e is! BlePairingLostException) {
          if (state.busy) state = const VehicleLinkState();
          return false;
        }
      }
      state = VehicleLinkState(
        phase: VehicleLinkPhase.failed,
        error: linkErrorText(e),
        needsSetup: _needsSetup(e),
      );
      return false;
    }
  }

  /// Taramadan, tek ve kısa deneme. Olmazsa `false`: araç menzilde değildir ya
  /// da telefon onu artık başka bir kimlikle görüyordur.
  Future<bool> _connectKnown(
    SmartAccessController controller,
    String deviceId,
    VehicleLinkTimings timings,
  ) async {
    _codeSkipped = true;
    try {
      await controller.connectWithRetry(
        deviceId: deviceId,
        maxAttempts: 1,
        linkTimeout: timings.known,
      );
      return true;
    } on BleProtocolException catch (e) {
      if (!e.retryable) rethrow;
      return false;
    } finally {
      _codeSkipped = false;
      _codeTimer?.cancel();
    }
  }

  /// Aracı tarar. Daha önce bağlanılan araç yakındaki aynı marka araçlara
  /// yeğlenir; kendiliğinden bağlanırken başkası hiç kabul edilmez.
  Future<BleScanResult> _find(
    BleTransport transport,
    PairedCar? known,
    VehicleLinkTimings timings,
  ) async {
    final waited = Stopwatch()..start();
    try {
      return await transport
          .scan()
          .firstWhere(
            (r) =>
                known == null ||
                known.matches(r.deviceId, r.name) ||
                (!_quiet && waited.elapsed > timings.known),
          )
          .timeout(timings.scan);
    } catch (_) {
      throw const _LinkFailure(
        'Araç bulunamadı. Aracın yakınında olduğunuzdan ve telefonunuzun '
        'Bluetooth özelliğinin açık olduğundan emin olun.',
        outOfRange: true,
      );
    }
  }

  void _finish({bool timed = true}) {
    _set(VehicleLinkPhase.connected);
    final reached = _reachedAfter;
    if (timed && reached != null) {
      _ref.read(lastLinkTimeProvider.notifier).state = LinkTime(
        reach: reached,
        verify: _elapsed.elapsed - reached,
      );
    }
    _reportCertificate(worked: true);
  }

  /// Bu telefonun seçili araca bağlandığı son kimlik ve ad.
  Future<PairedCar?> _knownCar() async {
    if (_knownRead) return _known;
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    final accountId = _ref.read(accountIdProvider);
    if (vin == null || accountId == null) return null;
    final car = await _ref
        .read(offlineVaultProvider)
        .readPairedCar(accountId, vin);
    if (!_knownRead) _known = car;
    _knownRead = true;
    return _known;
  }

  void _remember(PairedCar car) {
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    final accountId = _ref.read(accountIdProvider);
    if (vin == null || accountId == null || (_knownRead && _known == car)) {
      return;
    }
    _known = car;
    _knownRead = true;
    final vault = _ref.read(offlineVaultProvider);
    unawaited(vault.savePairedCar(accountId, vin, car, session: vault.session));
  }

  /// Yeni yenilenen sertifika araçta çalıştı mı? Çalışmadıysa sonraki deneme
  /// yedekteki eskisiyle yapılır.
  void _reportCertificate({required bool worked}) {
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    final accountId = _ref.read(accountIdProvider);
    if (vin == null || accountId == null) return;
    unawaited(
      _quietly(
        () => _ref
            .read(appCertificateSourceProvider)
            .report(vin: vin, accountId: accountId, worked: worked),
      ),
    );
  }

  /// Aracın eşleştirme isteğini başlatır ve kod girilip eşleşme tamamlanana
  /// kadar bekler. Tamamlanmazsa hata verir (bağlantıya GEÇİLMEZ).
  Future<void> _pair(
    BleScanResult found,
    int epoch,
    BleTransport transport,
    Future<bool?> Function(String) isBonded,
    VehicleLinkTimings timings,
  ) async {
    final subs = <StreamSubscription<Uint8List>>[];
    try {
      try {
        await transport.connect(found.deviceId, timeout: timings.connect);
      } catch (_) {
        // Bazı telefonlarda eşleşme sırasında bağlantı kopup yeniden kurulur;
        // sonucu eşleşme durumu belirler.
      }
      _check(epoch);
      await _quietly(transport.discoverServices);
      for (final c in SmartAccessChar.values) {
        // Korumalı karakteristiğe erişim, işletim sisteminin eşleştirmeyi
        // başlatmasını sağlar. Araca veri yazılmaz.
        subs.add(transport.subscribe(c).listen((_) {}, onError: (Object _) {}));
      }
      var waited = Duration.zero;
      while (true) {
        _check(epoch);
        if (await isBonded(found.name) == true) return;
        if (waited >= timings.pairing) {
          throw const _LinkFailure(
            'Eşleştirme tamamlanmadı. Yeniden deneyin ve telefonunuzda açılan '
            'Bluetooth eşleştirme penceresine 6 haneli kodu girin.',
          );
        }
        await Future<void>.delayed(timings.poll);
        waited += timings.poll;
      }
    } finally {
      for (final s in subs) {
        unawaited(s.cancel());
      }
      await _quietly(transport.disconnect);
    }
  }

  Future<void> _ensurePermission() async {
    final BlePermission result;
    try {
      result = await _ref.read(blePermissionProvider)();
    } catch (_) {
      throw const _LinkFailure(
        'Bluetooth izni alınamadı. Lütfen yeniden deneyin.',
      );
    }
    switch (result) {
      case BlePermission.granted:
        return;
      case BlePermission.denied:
        throw const _LinkFailure(
          'Araca bağlanmak için Bluetooth iznine ihtiyaç var.',
        );
      case BlePermission.permanentlyDenied:
        throw _LinkFailure(
          defaultTargetPlatform == TargetPlatform.iOS
              ? 'Bluetooth izni kapalı. Ayarlar > openTO66 bölümünden '
                    'Bluetooth\'u açın.'
              : 'Bluetooth izni kapalı. Telefon ayarlarında openTO66 için '
                    '"Yakındaki cihazlar" iznini açın.',
        );
      case BlePermission.bluetoothOff:
        throw const _LinkFailure('Bluetooth kapalı. Açıp yeniden deneyin.');
    }
  }

  /// Süren denemeyi iptal eder veya bağlantıyı kapatır.
  Future<void> disconnect() async {
    _epoch++;
    _cancels++;
    _autoPaused = true;
    final running = _running;
    state = const VehicleLinkState();
    await _quietly(_ref.read(smartAccessControllerProvider).disconnect);
    await _quietly(_ref.read(bleTransportProvider).disconnect);
    if (running != null) {
      await running;
      // İptal anında süren deneme bağlantıyı kurduysa onu da kapat.
      await _quietly(_ref.read(smartAccessControllerProvider).disconnect);
    }
    if (mounted) state = const VehicleLinkState();
  }

  void _set(VehicleLinkPhase p) {
    _phase = p;
    if (!mounted) return;
    // Kendiliğinden denemede ekran ancak araca ulaşılınca değişir.
    if (_quiet && _reachedAfter == null && p != VehicleLinkPhase.connected) {
      if (state.busy) state = const VehicleLinkState();
      return;
    }
    state = VehicleLinkState(phase: p);
  }

  void _check(int epoch) {
    if (!mounted || epoch != _epoch) throw const _Cancelled();
  }

  static Future<void> _quietly(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {
      // Bağlantı zaten kapalı olabilir.
    }
  }

  @override
  void dispose() {
    _epoch++;
    _codeTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}

bool _needsSetup(Object e) =>
    e is DigitalKeyMissingError ||
    (e is ApiHttpException && (e.statusCode == 400 || e.statusCode == 404));

/// Bağlantı hatasının sade, kullanıcıya dönük karşılığı.
String linkErrorText(Object e) {
  if (e is _LinkFailure) return e.message;
  if (_needsSetup(e)) {
    return 'Bu telefonda dijital anahtar yok. Önce dijital anahtarı kurun.';
  }
  if (e is ApiAuthException) {
    return 'Oturumunuzun süresi dolmuş. Lütfen yeniden giriş yapın.';
  }
  if (e is ApiNetworkException) {
    return 'Dijital anahtar bu telefona henüz indirilmemiş. İnternete bağlanıp '
        'yeniden deneyin; sonrasında internetsiz de çalışır.';
  }
  if (e is ApiException) {
    return 'İnternet bağlantısı kurulamadı. Bağlantınızı kontrol edip yeniden '
        'deneyin.';
  }
  if (e is HandshakeException && !e.retryable) {
    return 'Araç bu telefonu doğrulayamadı. Dijital anahtar kurulumunu yeniden '
        'çalıştırın.';
  }
  if (e is BlePairingLostException) {
    return 'Araç bu telefonun eşleşmesini silmiş. iPhone\'da Ayarlar > '
        'Bluetooth bölümünde aracın yanındaki bilgi düğmesine dokunup Bu Aygıtı '
        'Unut\'u seçin, sonra yeniden bağlanın.';
  }
  if (e is HandshakeException) {
    return 'Araca ulaşıldı ama bağlantı tamamlanamadı. Birkaç saniye bekleyip '
        'yeniden deneyin. Sorun sürerse telefonun Bluetooth ayarlarından '
        'aracın eşleşmesini kaldırın.';
  }
  return 'Araca bağlanılamadı. Araca yaklaşıp yeniden deneyin. Sorun sürerse '
      'telefonun Bluetooth ayarlarından aracın eşleşmesini kaldırın.';
}

/// Araç komutu hatasının sade karşılığı. Belirsiz sonuç açıkça söylenir.
String commandErrorText(Object e) {
  if (e is CommandRejectedException) {
    return switch (e.reason) {
      CommandRejection.busy => 'Önceki işlem sürüyor. Lütfen bekleyin.',
      CommandRejection.notReady => 'Araç bağlı değil. Önce araca bağlanın.',
      CommandRejection.staleStatus =>
        'Araçtan güncel durum bekleniyor. Birkaç saniye sonra yeniden deneyin.',
      CommandRejection.engineNotStartable =>
        'Araç şu anda çalıştırılamıyor. Anahtarın araç içinde olduğundan emin '
            'olun.',
      _ => 'Bu işlem şu anda yapılamıyor.',
    };
  }
  return 'Araçtan onay alınamadı. İşlemin gerçekleşip gerçekleşmediğini araçtan '
      'kontrol edin.';
}
