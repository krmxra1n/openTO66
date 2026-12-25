/// Smart Access BLE durum makinesi: bağlantı → el sıkışma → CarStatus → komut.
///
/// GÜVENLİK KURALLARI (kodla zorlanır, bkz. `command_gating_test.dart`):
///  * Araç komutu ([sendCommand]) ancak şu koşulların HEPSİ sağlanırsa
///    gönderilir; biri bile eksikse HİÇBİR BAYT YAZILMAZ ve
///    [CommandRejectedException] fırlatılır:
///      1. `FeatureFlags.bleVehicleCommands` AÇIK,
///      2. çağrıda [CommandApproval] (kullanıcı onayı + park/güvenli koşul
///         teyidi) — her çağrı için ayrı, saklanmaz/yeniden kullanılmaz,
///      3. komut `CarCommand.supported` içinde (STOP KOMUTU YOKTUR),
///      4. durum `ready` ve başka komut uçuşta değil,
///      5. taze, İMZASI DOĞRULANMIŞ CarStatus var,
///      6. `carStart` için `canStart != 0` (doğrulanmadı, fail-safe),
///      7. (varsa) enjekte edilen güvenlik denetimi onaylıyor.
///  * `connect()` tek denemedir; hata açık fırlatılır ve bağlantı kapatılır.
///    `connectWithRetry()` yalnız kullanıcının "Bağlan" eylemi için geçici
///    bağlantı/el sıkışma hatalarında sınırlı deneme yapar (varsayılan 3,
///    aralarda 2/4 sn). Araç komutları ve doğrulama hataları asla otomatik
///    tekrarlanmaz.
///  * İmzalama bu modülde YAPILMAZ: [MessageSigner] enjekte edilir
///    (secure_key modülü; private key export edilmez).
///  * Ham payload/imza/anahtar/challenge log'a ve olaylara YAZILMAZ.
///
/// KOMUT DÖNGÜSÜ (canlı HCI, 6 komutta aynı sıra DOĞRULANDI):
///   app → ILc `0x13` (`13 00 00 00 01 00 00 00`)
///   car → HLc `0x27` (10 B challenge)
///   app → HLc `0x23` (82 B: cmdTime ‖ challenge ‖ imza)
///   car → ILc `0x12` ACK (`12 02 52 00 01 00 00 00`: state=2, len=82)
///
/// EL SIKIŞMA (handshake) — RESMÎ UYGULAMANIN CANLI HCI KAYDIYLA DOĞRULANDI:
///  * Aboneliklerden sonra araç `ILc 0x10 state=0 u32=1` ile uygulama
///    sertifikasını ister. Uygulama ancak bu istekten sonra 0x21'i blok blok
///    yazar; her ara bloktan sonra aracın `state=1` ilerleme yanıtını,
///    son bloktan sonra `state=2` tamamlanma yanıtını bekler.
///  * Sertifika aktarımı tamamlanınca uygulama `ILc 0x10 state=0 u32=1` ile
///    aracın SAM public key'ini (0x21, 65 B) ister; gelen 0x21'i ILc
///    `0x10 state=2 u16=65 u32=0` ACK'iyle onaylar.
///  * Araç 0x27 challenge'ını gönderir, ardından `ILc 0x11 state=0 u32=1`
///    ile imzalı yanıtı ister. Uygulama 0x22'yi (74 B) yazar ve aracın
///    `state=2` yanıtını bekler; ardından kendi 0x27 challenge'ını yollar ve
///    `ILc 0x11 state=0 u32=0` ile aracın imzalı yanıtını ister.
///  * Gelen 0x22 (80 B) SAM anahtarıyla doğrulanır, `0x11 state=2 u16=80
///    u32=0` ACK'i yazılır; gelen 0x26 imza+sayaç doğrulamasından geçerse
///    `0x14 state=2 u16=85 u32=0` ACK'i yazılır (reddedilende ACK YOK).
///  * Uygulamanın gönderdiği tüm PACK_COMPLETE ACK'lerinde u32=0, 0x10 ve
///    0x13 isteklerinde u32=1, kendi 0x11 isteğinde u32=0 gözlendi.
/// "Hazır" (`ready`) ölçütü: SAM public key biliniyor VE en az bir 0x26
/// imza+sayaç doğrulamasından geçti.
///
/// DİĞER DOĞRULANMAMIŞ NOKTALAR:
///  * Birden fazla araç challenge'ı/tekrar istekleri için yeniden deneme yok;
///    yalnız tek el sıkışma turu desteklenir.
///  * cmdTime kaynağı: telefon saati (`clock`). Resmi uygulama araç Current
///    Time (1805/2A2B) okuyor; cmdTime'ın bundan türetilip türetilmediği bilinmiyor;
///  * 0x24/0x25 için payload yolu yok → desteklenmez;
///  * 0x21 uygulama sertifikasının 64 B kuyruğunun signing key'i doğrulanmadı
///    (sertifika baytlarını digitalkey modülü verir);
///  * gelen çoklu-blok HLc alan sırası asimetrisi canlı test edilmedi (bkz. hlc.dart).
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../core/app_config.dart';
import '../core/feature_flags.dart';
import '../core/mask.dart';
import 'ble_errors.dart';
import 'ble_transport.dart';
import 'car_status.dart';
import 'counter_guard.dart';
import 'ecdsa.dart';
import 'hlc.dart';
import 'ilc.dart';
import 'messages.dart';

/// `data`'yı imzalar, 64 bayt HAM `r‖s` döndürür (secure_key modülü sağlar).
typedef MessageSigner = Future<Uint8List> Function(Uint8List data);

/// `signMsg` gibi 128 karakter hex döndüren imzalayıcı.
typedef HexMessageSigner = Future<String> Function(Uint8List data);

/// Hex imzalayıcıyı BLE'ye yazılacak 64 bayt ham imzaya çeviren sarmalayıcı
/// ("signMsg 128 karakter hex dönerse BLE'ye yazmadan önce hex-decode").
MessageSigner signerFromHex(HexMessageSigner hexSigner) =>
    (data) async => hexDecodeSignature(await hexSigner(data));

/// Ek güvenlik denetimi: `null` → uygundur; metin → reddetme nedeni.
/// Park/güvenli koşul doğrulanmış CarStatus alanlarından türetilemediği için
/// (bit/enum anlamları doğrulanmadı) UI/uygulama katmanı bu kancayı doldurur.
typedef CommandSafetyCheck = String? Function(CarStatus status, int command);

/// Denetleyici durumları.
enum SmartAccessState {
  idle,
  scanning,
  connecting,
  discovering,
  negotiatingMtu,
  subscribing,
  handshaking,
  ready,
  commandInFlight,
  disconnected,
  failed,
}

/// Zaman aşımları. Aşımda yeniden deneme YOKTUR.
class SmartAccessTimeouts {
  const SmartAccessTimeouts({
    this.scan = const Duration(seconds: 15),
    this.connect = const Duration(seconds: 15),
    this.handshake = const Duration(seconds: 20),
    this.commandChallenge = const Duration(seconds: 5),
    this.commandAck = const Duration(seconds: 5),
    this.maxStatusAge = const Duration(seconds: 15),
  });

  final Duration scan;
  final Duration connect;
  final Duration handshake;

  /// ILc 0x13 → HLc 0x27 bekleme süresi.
  final Duration commandChallenge;

  /// HLc 0x23 → ILc 0x12 ACK bekleme süresi.
  final Duration commandAck;

  /// Komut için kabul edilen en eski doğrulanmış CarStatus yaşı.
  final Duration maxStatusAge;
}

/// Tek bir komut çağrısı için açık onay. Her çağrıda ayrıca oluşturulur.
class CommandApproval {
  const CommandApproval({
    required this.userConfirmed,
    required this.safeConditionConfirmed,
  });

  /// Onay yok (her zaman reddedilir).
  const CommandApproval.none()
    : userConfirmed = false,
      safeConditionConfirmed = false;

  /// Kullanıcı bu komutu bilinçli olarak onayladı.
  final bool userConfirmed;

  /// Kullanıcı park/güvenli koşulu teyit etti (araç park halinde, çevre güvenli).
  final bool safeConditionConfirmed;

  bool get isComplete => userConfirmed && safeConditionConfirmed;
}

/// Başarılı komut sonucu: araç 0x12 ACK'i (PACK_COMPLETE, len 82) verdi.
/// ACK komutun UYGULANDIĞI anlamına gelmez; sonucu CarStatus ile doğrulayın.
class CommandResult {
  const CommandResult({required this.command, required this.completedAt});

  final int command;
  final DateTime completedAt;
}

/// İmzası ve sayacı doğrulanmış CarStatus.
class VerifiedCarStatus {
  const VerifiedCarStatus({
    required this.status,
    required this.counter,
    required this.receivedAt,
  });

  final CarStatus status;
  final int counter;
  final DateTime receivedAt;
}

/// Olay türleri.
enum SmartAccessEventType {
  info,
  warning,
  protocolError,
  samKeyLearned,
  carAuthenticated,
  statusRejected,
  commandWritten,
}

/// Tanılama olayı. [message] HASSAS VERİ İÇERMEZ.
class SmartAccessEvent {
  const SmartAccessEvent(this.type, this.message, this.at);

  final SmartAccessEventType type;
  final String message;
  final DateTime at;

  @override
  String toString() => 'SmartAccessEvent(${type.name}: $message)';
}

/// HLc yazımından sonra aracın göndereceği ILc ilerleme/tamamlama yanıtı.
class _HlcProgressWaiter {
  _HlcProgressWaiter(this.command, {required this.expectComplete});

  final int command;

  /// `false` → `PRE_PACK_RECEIVED` (sonraki blok isteniyor);
  /// `true` → `PACK_COMPLETE`.
  final bool expectComplete;
  final Completer<void> completer = Completer<void>();
}

class SmartAccessController {
  SmartAccessController({
    required this.transport,
    required this._signer,
    required this._flags,
    Uint8List? samPublicKey,
    void Function(Uint8List samPublicKey)? onSamPublicKeyLearned,
    Future<Uint8List> Function()? appCertificateProvider,
    this._safetyCheck,
    CounterGuard? counterGuard,
    this._timeouts = const SmartAccessTimeouts(),
    DateTime Function()? clock,
    this._random,
  }) : _onSamKeyLearned = onSamPublicKeyLearned,
       _certProvider = appCertificateProvider,
       _guard = counterGuard ?? CounterGuard(),
       _clock = clock ?? DateTime.now {
    if (samPublicKey != null) {
      _adoptSamKey(Uint8List.fromList(samPublicKey), notify: false);
    }
  }

  /// Taşıma (gerçek ya da sahte).
  final BleTransport transport;

  final MessageSigner _signer;
  final FeatureFlags Function() _flags;
  final void Function(Uint8List)? _onSamKeyLearned;
  final Future<Uint8List> Function()? _certProvider;
  final CommandSafetyCheck? _safetyCheck;
  final CounterGuard _guard;
  final SmartAccessTimeouts _timeouts;
  final DateTime Function() _clock;
  final Random? _random;

  // -- yayın akışları ---------------------------------------------------------
  final StreamController<SmartAccessState> _stateCtrl =
      StreamController<SmartAccessState>.broadcast();
  final StreamController<VerifiedCarStatus> _statusCtrl =
      StreamController<VerifiedCarStatus>.broadcast();
  final StreamController<SmartAccessEvent> _eventCtrl =
      StreamController<SmartAccessEvent>.broadcast();

  SmartAccessState _state = SmartAccessState.idle;
  bool _disposed = false;

  // -- oturum durumu ----------------------------------------------------------
  Uint8List? _samKey;
  CarStatusVerifier? _verifier;
  VerifiedCarStatus? _lastStatus;
  bool _carAuthenticated = false;
  int _mtu = BleGatt.attMtu;

  HlcReassembler _cmdReasm = HlcReassembler();
  HlcReassembler _statusReasm = HlcReassembler();
  StreamSubscription<Uint8List>? _cmdSub;
  StreamSubscription<Uint8List>? _statusSub;
  StreamSubscription<BleLinkState>? _linkSub;

  /// Taşımanın bildirdiği kopma nedeni; bilinmiyorsa `null`.
  Object? _linkFailure;

  Future<void> _inbound = Future<void>.value();
  Future<void> _writeChain = Future<void>.value();

  Completer<void>? _handshake;
  int _handshakeEpoch = 0;
  Uint8List? _pendingCarChallenge;
  Uint8List? _ownChallenge;

  Uint8List? _appCertificate;
  bool _userCertificateRequested = false;
  bool _userCertificateSending = false;
  bool _userCertificateSent = false;
  bool _carSignedChallengeRequested = false;
  bool _carChallengeAnswerStarted = false;
  _HlcProgressWaiter? _hlcProgressWaiter;
  bool _retrying = false;

  bool _commandBusy = false;
  Completer<Uint8List>? _challengeWaiter;
  Completer<IlcMessage>? _ackWaiter;

  // -- genel okuma arayüzü ----------------------------------------------------

  SmartAccessState get state => _state;
  Stream<SmartAccessState> get stateStream => _stateCtrl.stream;

  /// Yalnızca imzası+sayacı doğrulanmış durumlar.
  Stream<VerifiedCarStatus> get statusStream => _statusCtrl.stream;

  /// Tanılama olayları (hassas veri yok).
  Stream<SmartAccessEvent> get events => _eventCtrl.stream;

  /// Son doğrulanmış durum (yoksa `null`).
  VerifiedCarStatus? get lastStatus => _lastStatus;

  /// SAM public key biliniyor mu?
  bool get hasSamPublicKey => _samKey != null;

  /// Araç 0x22 imzasıyla kimliğini kanıtladı mı (bu oturumda)?
  bool get carAuthenticated => _carAuthenticated;

  /// Öğrenilen/sabitlenen SAM public key'in kopyası (kalıcı saklama için).
  Uint8List? get samPublicKey =>
      _samKey == null ? null : Uint8List.fromList(_samKey!);

  // ===========================================================================
  // Bağlantı
  // ===========================================================================

  /// Tarar (gerekirse), bağlanır, keşfeder, MTU ister, abone olur, el
  /// sıkışmayı yürütür. HİÇBİR aşama yeniden denenmez; hata durumunda bağlantı
  /// kapatılır, durum `failed` olur ve hata fırlatılır.
  Future<void> connect({String? deviceId, Duration? linkTimeout}) async {
    _ensureAlive();
    if (_state != SmartAccessState.idle &&
        _state != SmartAccessState.disconnected &&
        _state != SmartAccessState.failed) {
      throw StateError('Zaten bağlı veya bağlanıyor: ${_state.name}');
    }
    _resetSession();
    final epoch = _handshakeEpoch;
    final handshake = Completer<void>();
    handshake.future.ignore();
    _handshake = handshake;
    // Sertifika ağdan gelirken tarama/bağlantı/keşif paralel ilerler; 0x21
    // ancak araç isteyince yazılır. Böylece ağ gecikmesi el sıkışma kritik
    // yoluna girmez ve araç 0x10 isteğini tekrarlamak zorunda kalmaz.
    final certificateLoad = _loadAppCertificate(epoch);
    certificateLoad.ignore();

    try {
      var id = deviceId;
      if (id == null) {
        _setState(SmartAccessState.scanning);
        id = (await _scanFirst()).deviceId;
      }

      _setState(SmartAccessState.connecting);
      await transport.connect(id, timeout: linkTimeout ?? _timeouts.connect);
      _linkSub = transport.linkState.listen(
        _onLinkState,
        onError: _onLinkError,
      );

      _setState(SmartAccessState.discovering);
      await transport.discoverServices();

      _setState(SmartAccessState.negotiatingMtu);
      final mtu = await transport.requestMtu(BleGatt.attMtu);
      if (mtu < HlcCodec.minMtu + 9) {
        throw const BleTransportException('MTU negotiation failed');
      }
      _mtu = mtu < BleGatt.attMtu ? mtu : BleGatt.attMtu;

      // Abonelik sırası: önce komut, sonra durum.
      _setState(SmartAccessState.subscribing);
      _cmdSub = transport
          .subscribe(SmartAccessChar.command)
          .listen(
            (v) => _enqueueInbound(SmartAccessChar.command, v),
            onError: (Object _) => _emit(
              SmartAccessEventType.protocolError,
              'Komut karakteristiği bildirim hatası.',
            ),
          );
      _statusSub = transport
          .subscribe(SmartAccessChar.status)
          .listen(
            (v) => _enqueueInbound(SmartAccessChar.status, v),
            onError: (Object _) => _emit(
              SmartAccessEventType.protocolError,
              'Durum karakteristiği bildirim hatası.',
            ),
          );

      _setState(SmartAccessState.handshaking);
      // İstek yükleme sırasında geldiyse aşağıdaki çağrı aktarımı başlatır.
      await certificateLoad;
      _maybeStartUserCertificateSend();

      await handshake.future.timeout(
        _timeouts.handshake,
        onTimeout: () => throw const HandshakeException(
          'El sıkışma zaman aşımı: doğrulanmış CarStatus alınamadı.',
          retryable: true,
        ),
      );
      if (_state == SmartAccessState.handshaking) {
        _setState(SmartAccessState.ready);
      }
    } catch (e) {
      // Kopmanın nedeni biliniyorsa sonuç odur; aşama hatası yalnızca belirtisi.
      final cause = _linkFailure ?? e;
      await _failAndCleanup(cause);
      if (cause != e) throw cause;
      rethrow;
    }
  }

  /// Kullanıcı için tek tuş: bağlanmayı en fazla [maxAttempts] kez dener.
  ///
  /// Yalnızca geçici bağlantı/el sıkışma hataları (taşıma hatası, bağlantı
  /// kopması, süre aşımı, ACK yazılamaması) yeniden denenir. Sertifika/anahtar
  /// doğrulama hatalarında tekrar anlamsızdır ve hemen durulur. Araç komutları
  /// bu yöntemden geçmez; komutlarda otomatik tekrar YOKTUR.
  Future<void> connectWithRetry({
    String? deviceId,
    Duration? linkTimeout,
    int maxAttempts = 3,
    List<Duration> retryDelays = const <Duration>[
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
  }) async {
    _ensureAlive();
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'En az 1 olmalı.');
    }
    if (_retrying) {
      throw StateError('Bağlantı denemeleri zaten sürüyor.');
    }
    _retrying = true;
    try {
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        _emit(
          SmartAccessEventType.info,
          'Bağlantı denemesi $attempt/$maxAttempts başlatıldı.',
        );
        try {
          await connect(deviceId: deviceId, linkTimeout: linkTimeout);
          return;
        } catch (e) {
          final canRetry =
              attempt < maxAttempts && e is BleProtocolException && e.retryable;
          if (!canRetry) {
            if (attempt > 1) {
              _emit(
                SmartAccessEventType.warning,
                'Bağlantı $attempt denemede kurulamadı; tekrar durduruldu.',
              );
            }
            rethrow;
          }
          final delay = retryDelays.isEmpty
              ? Duration.zero
              : retryDelays[(attempt - 1).clamp(0, retryDelays.length - 1)];
          _emit(
            SmartAccessEventType.warning,
            'Bağlantı denemesi $attempt/$maxAttempts başarısız: '
            '${e.message} ${delay.inSeconds} sn sonra yeniden denenecek.',
          );
          if (delay > Duration.zero) {
            await Future<void>.delayed(delay);
          }
          _ensureAlive();
        }
      }
    } finally {
      _retrying = false;
    }
  }

  /// Bağlantıyı kapatır. Bekleyen komut varsa başarısız olur.
  Future<void> disconnect() async {
    if (_state == SmartAccessState.idle) return;
    await _teardown(const CommandFailedException('Bağlantı kapatıldı.'));
    _setState(SmartAccessState.disconnected);
  }

  /// Kaynakları serbest bırakır.
  Future<void> dispose() async {
    if (_disposed) return;
    await _teardown(const CommandFailedException('Denetleyici kapatıldı.'));
    _disposed = true;
    await _stateCtrl.close();
    await _statusCtrl.close();
    await _eventCtrl.close();
  }

  // ===========================================================================
  // Komut
  // ===========================================================================

  /// Araç komutu gönderir (kilitle/aç/bagaj/start). Tüm koşullar sınıf
  /// başlığında; biri eksikse [CommandRejectedException] fırlar ve ARACA HİÇBİR
  /// ŞEY GİTMEZ. Başladıktan sonraki hatalarda [CommandFailedException]
  /// fırlar; sonuç BELİRSİZDİR ve OTOMATİK TEKRAR YOKTUR.
  Future<CommandResult> sendCommand(
    int command, {
    required CommandApproval approval,
  }) async {
    // --- 1) Kapılar: bu bloğun içinde HİÇ await yok, hiçbir bayt yazılmaz ---
    _checkGates(command, approval);

    _commandBusy = true;
    _setState(SmartAccessState.commandInFlight);
    final challengeWaiter = Completer<Uint8List>();
    final ackWaiter = Completer<IlcMessage>();
    challengeWaiter.future.ignore();
    ackWaiter.future.ignore();
    _challengeWaiter = challengeWaiter;
    _ackWaiter = ackWaiter;

    try {
      // --- 2) app → car ILc 0x13 ---
      await _writeIlc(
        const IlcMessage.request(BleMsg.requestPermissionCmd),
        SmartAccessChar.command,
      );

      // --- 3) car → app 0x27 (10 B challenge) ---
      final challenge = await challengeWaiter.future.timeout(
        _timeouts.commandChallenge,
        onTimeout: () => throw const CommandFailedException(
          'Araç challenge (0x27) göndermedi; komut gönderilmedi.',
        ),
      );

      // --- 4) imzala (dışarıdan) ve 0x23 yaz ---
      final time = _clock();
      final signedData = buildCommandSignedData(command, time, challenge);
      final Uint8List signature;
      try {
        signature = await _signer(signedData);
      } catch (_) {
        throw const CommandFailedException(
          'İmzalama başarısız; komut gönderilmedi.',
        );
      }
      if (signature.length != BleMessageSizes.signature) {
        throw const CommandFailedException(
          'İmza 64 bayt ham r‖s değil; komut gönderilmedi.',
        );
      }
      final payload = buildCommand(
        command: command,
        time: time,
        carChallenge: challenge,
        signature: signature,
      );
      await _sendHlc(BleMsg.appUserCmdMsg, payload);
      _emit(
        SmartAccessEventType.commandWritten,
        'Komut yazıldı (0x${command.toRadixString(16)}); ACK bekleniyor.',
      );

      // --- 5) car → app ILc 0x12 ACK ---
      final ack = await ackWaiter.future.timeout(
        _timeouts.commandAck,
        onTimeout: () => throw const CommandFailedException(
          'Araç ACK (0x12) göndermedi; sonuç BELİRSİZ, otomatik tekrar yok.',
        ),
      );
      if (ack.ackState != IlcAckState.packComplete ||
          ack.u16 != payload.length) {
        throw const CommandFailedException(
          'Beklenmeyen ACK içeriği; sonuç BELİRSİZ, otomatik tekrar yok.',
        );
      }
      // CarStatus ile sonuç doğrulaması çağıranın işidir (ACK ≠ uygulandı).
      return CommandResult(command: command, completedAt: _clock());
    } on CommandFailedException {
      rethrow;
    } on BleProtocolException catch (e) {
      throw CommandFailedException(
        '${e.message} Sonuç BELİRSİZ, otomatik tekrar yok.',
      );
    } catch (_) {
      throw const CommandFailedException(
        'Komut döngüsü beklenmeyen hatayla bitti; otomatik tekrar yok.',
      );
    } finally {
      _challengeWaiter = null;
      _ackWaiter = null;
      _commandBusy = false;
      if (_state == SmartAccessState.commandInFlight) {
        _setState(SmartAccessState.ready);
      }
    }
  }

  void _checkGates(int command, CommandApproval approval) {
    if (!_flags().bleVehicleCommands) {
      throw const CommandRejectedException(
        CommandRejection.featureFlagDisabled,
        'BLE araç komutları kapalı (bleVehicleCommands). Komut gönderilmedi.',
      );
    }
    if (!approval.isComplete) {
      throw const CommandRejectedException(
        CommandRejection.notApproved,
        'Açık kullanıcı onayı ve park/güvenli koşul teyidi yok. Komut gönderilmedi.',
      );
    }
    if (!CarCommand.supported.contains(command)) {
      throw CommandRejectedException(
        CommandRejection.unsupportedCommand,
        'Komut 0x${command.toRadixString(16)} desteklenmiyor (stop komutu yoktur).',
      );
    }
    if (_commandBusy) {
      throw const CommandRejectedException(
        CommandRejection.busy,
        'Previous Command did not finish',
      );
    }
    if (_state != SmartAccessState.ready) {
      throw CommandRejectedException(
        CommandRejection.notReady,
        'Bağlantı/el sıkışma hazır değil (${_state.name}). Komut gönderilmedi.',
      );
    }
    final status = _lastStatus;
    if (status == null ||
        _clock().difference(status.receivedAt) > _timeouts.maxStatusAge) {
      throw const CommandRejectedException(
        CommandRejection.staleStatus,
        'Taze, imzası doğrulanmış CarStatus yok. Komut gönderilmedi.',
      );
    }
    if (command == CarCommand.carStart && status.status.canStart == 0) {
      throw const CommandRejectedException(
        CommandRejection.engineNotStartable,
        'Engine not startable according to car status (doğrulanmadı, fail-safe).',
      );
    }
    final unsafe = _safetyCheck?.call(status.status, command);
    if (unsafe != null) {
      throw CommandRejectedException(CommandRejection.unsafeCondition, unsafe);
    }
  }

  // ===========================================================================
  // Gelen trafik
  // ===========================================================================

  void _enqueueInbound(SmartAccessChar ch, Uint8List raw) {
    if (_disposed) return;
    final copy = Uint8List.fromList(raw);
    _inbound = _inbound.then((_) => _processInbound(ch, copy));
  }

  /// Asla fırlatmaz.
  Future<void> _processInbound(SmartAccessChar ch, Uint8List raw) async {
    try {
      if (raw.isEmpty) {
        throw const BleMessageException('Boş bildirim.');
      }
      final id = raw[0];
      if (BleMsg.isIlc(id)) {
        await _onIlc(ch, IlcCodec.decode(raw));
      } else if (BleMsg.isHlc(id)) {
        final reasm = ch == SmartAccessChar.command ? _cmdReasm : _statusReasm;
        final msg = reasm.addRaw(raw);
        if (msg != null) await _onHlc(ch, msg);
      } else {
        throw BleMessageException(
          'Unknown command ID: 0x${id.toRadixString(16)}',
        );
      }
    } on BleProtocolException catch (e) {
      _emit(SmartAccessEventType.protocolError, e.message);
    } catch (_) {
      _emit(
        SmartAccessEventType.protocolError,
        'Gelen mesaj işlenirken beklenmeyen hata (${maskBytes(raw)}).',
      );
    }
  }

  Future<void> _onIlc(SmartAccessChar ch, IlcMessage m) async {
    if (m.command == BleMsg.requestAppUserCmd) {
      // Canlı döngü: araç 0x23'ü ILc 0x12 ACK'iyle onaylar.
      final w = _ackWaiter;
      if (w != null && !w.isCompleted) {
        w.complete(m);
      } else {
        _emit(
          SmartAccessEventType.warning,
          'Beklenmeyen ILc 0x12 (bekleyen komut yok); yok sayıldı.',
        );
      }
      return;
    }

    // Aktif HLc yazımının ilerleme/tamamlama yanıtı.
    final progress = _hlcProgressWaiter;
    if (progress != null && progress.command == m.command) {
      final wantState = progress.expectComplete
          ? IlcAckState.packComplete
          : IlcAckState.prePackReceived;
      if (m.ackState == wantState) {
        if (!progress.completer.isCompleted) progress.completer.complete();
      } else {
        _emit(
          SmartAccessEventType.warning,
          'Beklenmeyen ILc ilerleme durumu (0x${m.command.toRadixString(16)}); '
          'yok sayıldı.',
        );
      }
      return;
    }

    // state=0 → araçtan istek: ilgili karşılık yalnız bu istek gelince başlar.
    if (m.ackState == IlcAckState.firstPackWaiting) {
      switch (m.command) {
        case BleMsg.requestUserCertificate:
          // Araç uygulama sertifikasını (0x21) istiyor.
          _userCertificateRequested = true;
          _maybeStartUserCertificateSend();
          return;
        case BleMsg.requestSignedChallenge:
          // Araç, 0x27 challenge'ının imzalı yanıtını istiyor.
          if (_state == SmartAccessState.handshaking) {
            _carSignedChallengeRequested = true;
            _maybeRespondToCarChallenge();
          } else {
            _emit(
              SmartAccessEventType.warning,
              'El sıkışma dışında ILc 0x11 isteği; yok sayıldı.',
            );
          }
          return;
        default:
          _emit(
            SmartAccessEventType.warning,
            'Beklenmeyen araç ILc isteği (0x${m.command.toRadixString(16)}); '
            'yok sayıldı.',
          );
          return;
      }
    }

    _emit(
      SmartAccessEventType.warning,
      'Beklenen yazma yokken ILc yanıtı (0x${m.command.toRadixString(16)}, '
      'state=${m.ackState}); yok sayıldı.',
    );
  }

  Future<void> _onHlc(SmartAccessChar ch, HlcMessage m) async {
    switch (m.command) {
      case BleMsg.userCertificateMsg:
        await _onCarPublicKey(ch, m.payload);
      case BleMsg.signedChallengeMsg:
        await _onCarSignedChallenge(ch, m.payload);
      case BleMsg.randChallengeMsg:
        await _onCarChallenge(parseCarChallenge(m.payload));
      case BleMsg.samAppStatusMsg:
        await _onCarStatus(ch, m.payload);
      default:
        // 0x23 car→app, 0x24, 0x25: bu build'de payload yolu yok.
        _emit(
          SmartAccessEventType.warning,
          'Desteklenmeyen HLc mesajı (0x${m.command.toRadixString(16)}); yok sayıldı.',
        );
    }
  }

  // -- 0x21 car → app: SAM public key -----------------------------------------
  Future<void> _onCarPublicKey(SmartAccessChar ch, Uint8List payload) async {
    final key = parseCarPublicKey(payload);
    EcdsaP256.decodePublicKey(key); // eğri üzerinde mi
    final known = _samKey;
    if (known != null) {
      if (!_bytesEqual(known, key)) {
        final e = const HandshakeException(
          'Araç public key sabitlenmiş SAM anahtarıyla uyuşmuyor.',
        );
        _failHandshake(e);
        throw e;
      }
    } else {
      _adoptSamKey(key, notify: true);
    }
    final acked = await _ack(ch, BleMsg.requestUserCertificate, payload.length);
    if (!acked) {
      _failHandshake(
        const HandshakeException(
          'SAM anahtarı doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.',
          retryable: true,
        ),
      );
      return;
    }
    // Araç challenge'ı/0x11 isteği anahtardan önce geldiyse sıra şimdi tamamlanır.
    _maybeRespondToCarChallenge();
    _maybeReady();
  }

  // -- 0x27 car → app: araç challenge'ı ----------------------------------------
  Future<void> _onCarChallenge(Uint8List challenge) async {
    final waiter = _challengeWaiter;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(challenge); // komut döngüsü
      return;
    }
    if (_state != SmartAccessState.handshaking) {
      _emit(
        SmartAccessEventType.warning,
        'Beklenmeyen araç challenge (0x27); yok sayıldı.',
      );
      return;
    }
    if (_pendingCarChallenge != null || _carChallengeAnswerStarted) {
      _emit(
        SmartAccessEventType.warning,
        'Yinelenen araç challenge (0x27); yok sayıldı.',
      );
      return;
    }
    // Resmî sıra: önce araç challenge'ı (0x27), hemen ardından ILc 0x11
    // isteği gelir. İmza ancak 0x11 isteğinden sonra atılır.
    _pendingCarChallenge = challenge;
    _maybeRespondToCarChallenge();
  }

  /// Araç challenge'ı ve ILc 0x11 isteği ikisi de hazır olduğunda başlar.
  /// İşlem, gelen mesaj kuyruğunu bloke etmemek için ayrı görevde yürür;
  /// böylece aracın ilerleme yanıtları işlenebilir.
  void _maybeRespondToCarChallenge() {
    if (_state != SmartAccessState.handshaking ||
        !_carSignedChallengeRequested ||
        _carChallengeAnswerStarted) {
      return;
    }
    final challenge = _pendingCarChallenge;
    if (challenge == null || _samKey == null) return;
    _carChallengeAnswerStarted = true;
    final epoch = _handshakeEpoch;
    _launchHandshakeTask(epoch, () => _respondToCarChallenge(challenge, epoch));
  }

  /// El sıkışma: araç challenge'ını imzala → 0x22 (74 B) yaz, aracın
  /// `ILc 0x11 state=2` yanıtını bekle; sonra kendi 0x27 challenge'ını yaz ve
  /// `ILc 0x11 state=0 u32=0` ile aracın imzasını iste.
  Future<void> _respondToCarChallenge(Uint8List carChallenge, int epoch) async {
    final Uint8List sig;
    try {
      sig = await _signer(carChallenge);
    } catch (_) {
      throw const HandshakeException(
        'Araç challenge imzalanamadı; el sıkışma tamamlanamadı.',
      );
    }
    if (sig.length != BleMessageSizes.signature) {
      throw const HandshakeException(
        'ERROR: Signature is null/geçersiz uzunluk',
      );
    }
    if (!_isActiveHandshake(epoch)) return;
    await _sendHlcWithProgress(
      BleMsg.signedChallengeMsg,
      buildSignedChallenge(carChallenge, sig),
      epoch,
      ilcCommand: BleMsg.requestSignedChallenge,
    );
    if (!_isActiveHandshake(epoch)) return;
    _pendingCarChallenge = null;

    final own = randomChallenge10(_random);
    _ownChallenge = own;
    await _sendHlc(BleMsg.randChallengeMsg, own);
    if (!_isActiveHandshake(epoch)) return;
    await _writeIlc(
      const IlcMessage.request(BleMsg.requestSignedChallenge, u32: 0),
      SmartAccessChar.command,
    );
  }

  // -- 0x22 car → app: aracın imzalı yanıtı -------------------------------------
  Future<void> _onCarSignedChallenge(
    SmartAccessChar ch,
    Uint8List payload,
  ) async {
    final own = _ownChallenge;
    final sam = _samKey;
    if (own == null || sam == null) {
      _emit(
        SmartAccessEventType.warning,
        'İstenmemiş araç 0x22 mesajı; yok sayıldı.',
      );
      return;
    }
    final msg = parseCarSignedChallenge(payload);
    if (!_bytesEqual(msg.challenge, own) ||
        !EcdsaP256.verify(msg.signedData, msg.signature, sam)) {
      final e = const HandshakeException(
        'ERROR: The signature of the car couldn\'t be validated',
      );
      _failHandshake(e);
      throw e;
    }
    _ownChallenge = null;
    _carAuthenticated = true;
    _emit(
      SmartAccessEventType.carAuthenticated,
      'Araç imzası SAM anahtarıyla doğrulandı.',
    );
    final acked = await _ack(ch, BleMsg.requestSignedChallenge, payload.length);
    if (!acked) {
      _failHandshake(
        const HandshakeException(
          'Araç imzası doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.',
          retryable: true,
        ),
      );
    }
  }

  // -- 0x26 car → app: durum -----------------------------------------------------
  Future<void> _onCarStatus(SmartAccessChar ch, Uint8List payload) async {
    final verifier = _verifier;
    if (verifier == null) {
      _emit(
        SmartAccessEventType.statusRejected,
        'SAM public key yok; CarStatus doğrulanamadı, yok sayıldı.',
      );
      return;
    }
    final verdict = verifier.verify(payload);
    if (!verdict.isAccepted) {
      _emit(
        SmartAccessEventType.statusRejected,
        'CarStatus reddedildi: ${verdict.rejection!.name}.',
      );
      return; // ACK YAZILMAZ (doğrulanmadı)
    }
    final verified = VerifiedCarStatus(
      status: verdict.status!,
      counter: verdict.counter!,
      receivedAt: _clock(),
    );
    _lastStatus = verified;
    if (!_statusCtrl.isClosed) _statusCtrl.add(verified);
    final acked = await _ack(ch, BleMsg.requestSamAppStatus, payload.length);
    if (!acked) {
      if (_state == SmartAccessState.handshaking) {
        _failHandshake(
          const HandshakeException(
            'CarStatus doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.',
            retryable: true,
          ),
        );
      }
      return;
    }
    _maybeReady();
  }

  // ===========================================================================
  // Yazma yardımcıları
  // ===========================================================================

  /// Uygulama sertifikasını ağdan/DIŞARI'dan bir kez yükler. Araç istemeden
  /// gönderilmez; istek gelmeden önce hata varsa bağlantı açık hatayla biter.
  Future<void> _loadAppCertificate(int epoch) async {
    final provider = _certProvider;
    if (provider == null) {
      throw const HandshakeException(
        'Uygulama sertifikası sağlanamadı (0x21). Önce dijital anahtar '
        'sağlama adımlarını tamamlayın.',
      );
    }
    final Uint8List cert;
    try {
      cert = await provider();
    } catch (e) {
      final detail = e is BleProtocolException
          ? e.message
          : e is StateError
          ? e.message
          : 'sertifika sağlayıcısı hatası (${e.runtimeType})';
      throw HandshakeException('Uygulama sertifikası alınamadı: $detail');
    }
    if (cert.length != 247) {
      throw HandshakeException(
        'Uygulama sertifikası 247 bayt olmalı (${cert.length} bayt).',
      );
    }
    // Eski bir bağlantı denemesinden kalan ağ yanıtı yeni oturumu ezmesin.
    if (epoch == _handshakeEpoch) {
      _appCertificate = Uint8List.fromList(cert);
    }
  }

  void _maybeStartUserCertificateSend() {
    if (_state != SmartAccessState.handshaking ||
        !_userCertificateRequested ||
        _userCertificateSending ||
        _userCertificateSent ||
        _appCertificate == null) {
      return;
    }
    _userCertificateSending = true;
    final epoch = _handshakeEpoch;
    _launchHandshakeTask(epoch, () async {
      try {
        await _sendUserCertificate(epoch);
      } finally {
        if (epoch == _handshakeEpoch) _userCertificateSending = false;
      }
    });
  }

  /// 0x21'i araç ILc 0x10(state=0) ile istedikten sonra yazar. Çok bloklu
  /// aktarımda her blok için aracın state=1 ilerleme yanıtı beklenir; son
  /// blok state=2 ile onaylanınce aracın SAM sertifikası istenir.
  Future<void> _sendUserCertificate(int epoch) async {
    final cert = _appCertificate;
    if (cert == null) return;
    await _sendHlcWithProgress(
      BleMsg.userCertificateMsg,
      cert,
      epoch,
      ilcCommand: BleMsg.requestUserCertificate,
    );
    if (!_isActiveHandshake(epoch)) return;
    _userCertificateSent = true;
    await _writeIlc(
      const IlcMessage.request(BleMsg.requestUserCertificate),
      SmartAccessChar.command,
    );
  }

  Future<void> _sendHlcWithProgress(
    int command,
    Uint8List payload,
    int epoch, {
    required int ilcCommand,
  }) async {
    final blocks = HlcCodec.encode(command, payload, mtu: _mtu);
    for (var i = 0; i < blocks.length; i++) {
      if (!_isActiveHandshake(epoch)) return;
      await _writeHlcBlockAndAwaitProgress(
        ilcCommand,
        blocks[i],
        expectComplete: i == blocks.length - 1,
      );
    }
    if (epoch == _handshakeEpoch) {
      _emit(
        SmartAccessEventType.info,
        'APP→CAR ${maskBytes(blocks.first)} blok=${blocks.length}',
      );
    }
  }

  /// Bir HLc bloğunu yazar ve aracın aynı ILc komutundaki ilerleme yanıtını
  /// bekler. Bekleyici yazmadan ÖNCE kurulur; yanıt yazma sırasında gelse bile
  /// kaybolmaz. Hata/zaman aşımında otomatik tekrar yoktur.
  Future<void> _writeHlcBlockAndAwaitProgress(
    int command,
    Uint8List block, {
    required bool expectComplete,
  }) async {
    final waiter = _HlcProgressWaiter(command, expectComplete: expectComplete);
    waiter.completer.future.ignore();
    _hlcProgressWaiter = waiter;
    try {
      await _serial(
        () => transport.writeRequest(SmartAccessChar.command, block),
      );
      await waiter.completer.future;
    } finally {
      if (identical(_hlcProgressWaiter, waiter)) _hlcProgressWaiter = null;
    }
  }

  bool _isActiveHandshake(int epoch) =>
      epoch == _handshakeEpoch && _state == SmartAccessState.handshaking;

  /// Gelen mesaj işleyicisini bloke etmeden el sıkışma adımı yürütür; hata
  /// yalnız aynı bağlantı oturumundaysa connect()'in beklediği future'ı bozar.
  void _launchHandshakeTask(int epoch, Future<void> Function() action) {
    unawaited(() async {
      try {
        await action();
      } catch (e) {
        if (epoch == _handshakeEpoch) _failHandshake(e);
      }
    }());
  }

  /// HLc mesajını `mtu - 8` boyutlu bloklara bölüp komut karakteristiğine sırayla yazar.
  Future<void> _sendHlc(int command, Uint8List payload) => _serial(() async {
    final blocks = HlcCodec.encode(command, payload, mtu: _mtu);
    for (final b in blocks) {
      await transport.writeRequest(SmartAccessChar.command, b);
    }
    // Yalnızca uzunluk + mesaj id (mask.dart); payload içeriği açılmaz.
    _emit(
      SmartAccessEventType.info,
      'APP→CAR ${maskBytes(blocks.first)} blok=${blocks.length}',
    );
  });

  Future<void> _writeIlc(IlcMessage m, SmartAccessChar ch) => _serial(() async {
    await transport.writeRequest(ch, IlcCodec.encode(m));
  });

  /// PACK_COMPLETE ACK'i, mesajın geldiği karakteristiğe (canlı HCI'da
  /// 0x21/0x22 command, 0x26 status karakteristiğinden ACK'lendi; u32=0).
  /// Yazma hatası yutulmaz ama bu mesajın işlenmesini bozmaz; retry YOK.
  Future<bool> _ack(SmartAccessChar ch, int pendingCommand, int length) async {
    try {
      await _writeIlc(
        IlcMessage.complete(pendingCommand, payloadLength: length),
        ch,
      );
      return true;
    } catch (_) {
      _emit(
        SmartAccessEventType.protocolError,
        'Error sending Ack (ILc 0x${pendingCommand.toRadixString(16).padLeft(2, '0')})',
      );
      return false;
    }
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _writeChain.then((_) => op());
    _writeChain = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // ===========================================================================
  // Durum / temizlik
  // ===========================================================================

  void _adoptSamKey(Uint8List key, {required bool notify}) {
    EcdsaP256.decodePublicKey(key); // geçersizse açık hata
    _samKey = Uint8List.fromList(key);
    _verifier = CarStatusVerifier(samPublicKey: _samKey!, guard: _guard);
    if (notify) {
      _emit(
        SmartAccessEventType.samKeyLearned,
        'SAM public key öğrenildi (ilk kullanımda güven); sabitlendi.',
      );
      _onSamKeyLearned?.call(Uint8List.fromList(key));
    }
  }

  void _maybeReady() {
    final h = _handshake;
    if (h == null || h.isCompleted) return;
    if (_samKey != null && _lastStatus != null) h.complete();
  }

  void _failHandshake(Object error) {
    final h = _handshake;
    if (h != null && !h.isCompleted) h.completeError(error);
  }

  void _onLinkError(Object e) {
    _linkFailure = e;
    _failHandshake(e);
  }

  void _onLinkState(BleLinkState s) {
    if (s != BleLinkState.disconnected) return;
    if (_state == SmartAccessState.idle ||
        _state == SmartAccessState.disconnected ||
        _state == SmartAccessState.failed) {
      return;
    }
    _emit(
      SmartAccessEventType.warning,
      'Bağlantı koptu. Otomatik yeniden bağlanma YOK.',
    );
    _failWaiters(const CommandFailedException('Bağlantı koptu.'));
    _failHandshake(
      const HandshakeException('Bağlantı koptu.', retryable: true),
    );
    _cancelSubscriptions();
    _setState(SmartAccessState.disconnected);
  }

  void _failWaiters(Object error) {
    final c = _challengeWaiter;
    if (c != null && !c.isCompleted) c.completeError(error);
    final a = _ackWaiter;
    if (a != null && !a.isCompleted) a.completeError(error);
    final p = _hlcProgressWaiter;
    if (p != null && !p.completer.isCompleted) {
      p.completer.completeError(error);
    }
  }

  Future<void> _failAndCleanup(Object error) async {
    _emit(
      SmartAccessEventType.warning,
      'Bağlantı/el sıkışma başarısız: ${error is BleProtocolException ? error.message : error.runtimeType}. '
      'Otomatik yeniden deneme YOK.',
    );
    await _teardown(error);
    _setState(SmartAccessState.failed);
  }

  Future<void> _teardown(Object waiterError) async {
    _failWaiters(waiterError);
    _failHandshake(waiterError);
    _cancelSubscriptions();
    try {
      await transport.disconnect();
    } catch (_) {
      // Kapatma hatası yutulur (zaten kopuyor); yeniden deneme yok.
    }
  }

  void _cancelSubscriptions() {
    _cmdSub?.cancel();
    _statusSub?.cancel();
    _linkSub?.cancel();
    _cmdSub = null;
    _statusSub = null;
    _linkSub = null;
    _cmdReasm.reset();
    _statusReasm.reset();
  }

  void _resetSession() {
    _handshakeEpoch++;
    _linkFailure = null;
    _lastStatus = null;
    _carAuthenticated = false;
    _appCertificate = null;
    _userCertificateRequested = false;
    _userCertificateSending = false;
    _userCertificateSent = false;
    _carSignedChallengeRequested = false;
    _carChallengeAnswerStarted = false;
    _hlcProgressWaiter = null;
    _pendingCarChallenge = null;
    _ownChallenge = null;
    _mtu = BleGatt.attMtu;
    _cmdReasm = HlcReassembler();
    _statusReasm = HlcReassembler();
  }

  Future<BleScanResult> _scanFirst() async {
    final completer = Completer<BleScanResult>();
    final sub = transport.scan().listen(
      (r) {
        if (!completer.isCompleted) completer.complete(r);
      },
      onError: (Object _) {
        if (!completer.isCompleted) {
          completer.completeError(
            const BleTransportException('Tarama hatası.'),
          );
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(
            const BleTransportException('Tarama bitti; cihaz bulunamadı.'),
          );
        }
      },
    );
    try {
      return await completer.future.timeout(
        _timeouts.scan,
        onTimeout: () => throw const BleTransportException(
          'Cihaz bulunamadı (tarama zaman aşımı).',
        ),
      );
    } finally {
      await sub.cancel();
    }
  }

  void _setState(SmartAccessState s) {
    if (_state == s) return;
    _state = s;
    if (!_stateCtrl.isClosed) _stateCtrl.add(s);
  }

  void _emit(SmartAccessEventType type, String message) {
    if (_eventCtrl.isClosed) return;
    _eventCtrl.add(SmartAccessEvent(type, message, _clock()));
  }

  void _ensureAlive() {
    if (_disposed) throw StateError('Denetleyici kapatıldı.');
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
