/// Telefon tarafı saat oturumu denetleyicisi.
///
/// [WatchMessageType] mesajlarını işler; UI ekranı içermez.
/// - `watchPublishPubKey`: saatin public key'iyle sertifika üretir ve
///   `watchCertShared` ile geri yollar.
/// - `refreshDeviceInfo`: araç verisini yeniler, saate yeni bağlam yollar;
///   saatin bildirdiği anahtar geçerliliğini saklar.
/// - `jwt`: güncel JWT verisini saate yollar.
/// - `climate`: saatten gelen klima isteğini bir kez uygular, sonucu saate
///   yollar.
/// - `action1..action4`: anlamları doğrulanmadığı için araç komutuna ÇEVRİLMEZ.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../digitalkey/certificate_dates.dart';
import '../offline/offline_vault.dart' show WatchKeyRecord;
import 'watch_certificate_service.dart';
import 'watch_models.dart';
import 'watch_snapshot.dart';
import 'watch_transport.dart';

typedef WatchCertificateProvisioner = Future<String?> Function(
  String watchPublicKeyHex,
);
typedef WatchSessionLoader = Future<WatchSessionPayload?> Function();
typedef WatchVehicleRefresher = Future<void> Function();

/// İsteği uygular ve saate dönecek durumu ([buildWatchClimate]) verir.
typedef WatchClimateHandler = Future<Map<String, dynamic>> Function(
  WatchClimateRequest request,
);

typedef WatchKeyLoader = Future<WatchKeyRecord?> Function();
typedef WatchKeySaver = Future<void> Function(WatchKeyRecord? record);

class WatchController extends StateNotifier<WatchState> {
  WatchController({
    required this.transport,
    required this.provisionCertificate,
    required this.loadSession,
    required this.refreshVehicleData,
    required this.applyClimate,
    required this.loadKey,
    required this.saveKey,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       super(const WatchState());

  final WatchTransport transport;
  final WatchCertificateProvisioner provisionCertificate;
  final WatchSessionLoader loadSession;
  final WatchVehicleRefresher refreshVehicleData;
  final WatchClimateHandler applyClimate;

  /// Saatteki anahtarın telefonda saklanan geçerliliği.
  final WatchKeyLoader loadKey;
  final WatchKeySaver saveKey;
  final DateTime Function() _now;

  StreamSubscription<WatchMessage>? _subscription;
  bool _initializing = false;

  /// Bu oturumda üretilen son sertifika. Yanıt yolda kaybolup saat yeniden
  /// isterse sunucuda ikinci bir sertifika oluşturulmaz. State'e yazılmaz.
  ({String key, String certificate})? _lastCertificate;
  bool _provisioning = false;

  /// Saatteki anahtar bilgisinin kaç kez değiştiği; geç biten okuma ezmesin.
  int _keyChanges = 0;

  WatchState _next({
    bool? initialized,
    WatchCapabilities? capabilities,
    WatchSharePhase? sharePhase,
    bool? busy,
    WatchKeyRecord? Function()? key,
    String? notice,
  }) {
    return WatchState(
      initialized: initialized ?? state.initialized,
      capabilities: capabilities ?? state.capabilities,
      sharePhase: sharePhase ?? state.sharePhase,
      busy: busy ?? state.busy,
      key: key == null ? state.key : key(),
      notice: notice ?? state.notice,
      noticeId: notice == null ? state.noticeId : state.noticeId + 1,
    );
  }

  /// Saatten gelen mesajları dinler. Birden çok çağrı aynı aboneyi kullanır.
  void listen() {
    _subscription ??= transport.messages.listen(
      (m) => unawaited(_onMessage(m)),
      onError: (_) {
        if (mounted) {
          state = _next(notice: 'Saatten geçersiz veri alındı.');
        }
      },
    );
  }

  /// Platform desteğini kontrol et, mesaj akışına abone ol ve uygunsa ilk
  /// bağlamı saate gönder.
  Future<void> initialize() async {
    if (_initializing) return;
    _initializing = true;
    try {
      listen();
      unawaited(_restoreKey());
      final caps = await _safeCapabilities();
      if (!mounted) return;
      state = _next(
        initialized: true,
        capabilities: caps,
        sharePhase: caps.supported && caps.paired
            ? WatchSharePhase.awaitingWatchKey
            : WatchSharePhase.idle,
      );
      if (caps.canUpdateContext) await sendInitialContext();
    } finally {
      _initializing = false;
    }
  }

  /// Bağlantı durumunu tazeden okur (plugin'de reachability stream'i yok).
  Future<void> refreshCapabilities({bool syncContext = true}) async {
    final caps = await _safeCapabilities();
    if (!mounted) return;
    state = _next(
      initialized: true,
      capabilities: caps,
      sharePhase: caps.supported && caps.paired
          ? (state.sharePhase == WatchSharePhase.idle
                ? WatchSharePhase.awaitingWatchKey
                : state.sharePhase)
          : WatchSharePhase.idle,
    );
    if (syncContext && caps.canUpdateContext) await sendInitialContext();
  }

  /// Güncel oturum bağlamını (`jwtData` + araç özeti) application context'e
  /// yazar. Saat erişilebilir olmasa da platform eşliyse sıraya alınır.
  Future<void> sendInitialContext() async {
    if (!state.canUpdateContext) return;
    final WatchSessionPayload? session;
    try {
      session = await loadSession();
    } catch (_) {
      if (mounted) state = _next(notice: 'Saat verisi hazırlanamadı.');
      return;
    }
    if (session == null) return;
    try {
      await transport.updateApplicationContext(
        WatchMessage(
          type: WatchMessageType.initialContext,
          accountId: session.accountId,
          jwtData: session.jwtData,
          vehicleData: session.vehicleData,
          bluetooth: session.bluetooth,
          // Son geçerli sertifikayı oturum bağlamına da iliştir. Böylece
          // uygulama context'i yenilenirken önceki sertifika kuyruğu ezilse
          // bile saat aynı pakette oturumu ve sertifikayı alabilir.
          certificateBase64: _lastCertificate?.certificate,
        ),
      );
    } catch (_) {
      if (mounted) state = _next(notice: 'Saat bağlamı güncellenemedi.');
    }
  }

  Future<void> _onMessage(WatchMessage m) async {
    if (!mounted) return;
    switch (m.type) {
      case WatchMessageType.watchPublishPubKey:
        await _onWatchPublicKey(m.pubKey);
      case WatchMessageType.refreshDeviceInfo:
        // Alan yoksa saat uygulaması eskidir; bilinen korunur.
        if (m.keyInfo case final Map<Object?, Object?> info) {
          _rememberKey(
            CertificateDates.fromMillis(
              info['issuedAtMs'],
              info['expiresAtMs'],
            ),
          );
        }
        await _onRefreshRequest();
      case WatchMessageType.jwt:
        await _onJwtRequest();
      case WatchMessageType.deleteCarData:
        // Saatten gelen silme isteği: platforma aynı türde yanıt verilir.
        await _sendSafe(
          const WatchMessage(type: WatchMessageType.deleteCarData),
        );
        _rememberKey(null);
      case WatchMessageType.climate:
        final request = WatchClimateRequest.tryParse(m.climate);
        if (request != null) await sendClimate(await applyClimate(request));
      case WatchMessageType.action1 ||
          WatchMessageType.action2 ||
          WatchMessageType.action3 ||
          WatchMessageType.action4:
        state = _next(notice: 'Saatten gelen bu komut henüz desteklenmiyor.');
      case WatchMessageType.initialContext ||
          WatchMessageType.signOutContext ||
          WatchMessageType.watchCertShared:
        // Telefon→saat yönündeki türler; gelen kopya yok sayılır.
        return;
    }
  }

  Future<WatchCapabilities> _safeCapabilities() async {
    try {
      return await transport.getCapabilities();
    } catch (_) {
      return const WatchCapabilities();
    }
  }

  Future<void> _onWatchPublicKey(String? rawKey) async {
    final key = rawKey?.trim().toLowerCase();
    if (!isValidWatchPublicKeyHex(key)) {
      state = _next(
        sharePhase: WatchSharePhase.failed,
        notice: 'Saatten gelen anahtar geçersiz.',
      );
      return;
    }
    // Süren istek bitince yanıtı saate gider; ikincisi başlatılmaz.
    if (_provisioning) return;
    _provisioning = true;
    state = _next(busy: true, sharePhase: WatchSharePhase.creatingCertificate);
    final String? certificateBase64;
    try {
      final last = _lastCertificate;
      certificateBase64 =
          last != null && last.key == key && !_isDueForRenewal(last.certificate)
          ? last.certificate
          : await provisionCertificate(key!);
    } catch (e) {
      if (!mounted) return;
      state = _next(
        busy: false,
        sharePhase: WatchSharePhase.failed,
        notice: e is WatchCertificateException
            ? e.message
            : 'Saat sertifikası oluşturulamadı.',
      );
      return;
    } finally {
      _provisioning = false;
    }
    if (!mounted) return;
    if (certificateBase64 == null || certificateBase64.isEmpty) {
      state = _next(
        busy: false,
        sharePhase: WatchSharePhase.failed,
        notice: 'Saat sertifikası oluşturulamadı.',
      );
      return;
    }
    _lastCertificate = (key: key!, certificate: certificateBase64);
    final caps = await _safeCapabilities();
    if (!mounted) return;
    state = _next(
      capabilities: caps,
      sharePhase: WatchSharePhase.sharingCertificate,
    );
    final message = WatchMessage(
      type: WatchMessageType.watchCertShared,
      certificateBase64: certificateBase64,
    );
    // Anlık mesaj yalnız saat tam o anda erişilebilirken teslim edilir.
    // Sertifika hazırlığı birkaç saniye sürdüğünden mesajı tek kanala bırakmak
    // riskli: uygulama context'i kuyrukludur, saat öne gelince teslim edilir.
    // Bu yüzden önce context'e yaz, mümkünse aynı mesajı ayrıca anlık gönder.
    var queued = false;
    if (caps.canUpdateContext) {
      try {
        await transport.updateApplicationContext(message);
        queued = true;
      } catch (_) {
        // Anlık mesaj hâlâ denenebilir.
      }
    }
    var sentNow = false;
    if (caps.canSendMessage) {
      try {
        await transport.sendMessage(message);
        sentNow = true;
      } catch (_) {
        // Kuyruklu context başarılıysa tekrar deneme gerekmez.
      }
    }
    if (!queued && !sentNow) {
      if (mounted) {
        state = _next(
          busy: false,
          sharePhase: WatchSharePhase.failed,
          notice: 'Saat sertifikası gönderilemedi.',
        );
      }
      return;
    }
    if (_datesOf(certificateBase64) case final dates?) {
      _rememberKey(dates);
    }
    if (mounted) {
      state = _next(
        busy: false,
        sharePhase: WatchSharePhase.shared,
        notice: 'Saatle güvenli anahtar paylaşıldı.',
      );
    }
  }

  /// Yalnızca bilgi satırları içindir: eşitleme ve sertifika akışı bunu
  /// beklemez, okunamaması onları etkilemez.
  Future<void> _restoreKey() async {
    final changes = _keyChanges;
    try {
      final stored = await loadKey();
      // Bu arada saatten gelen bilgi (veya silme) saklanandan yenidir.
      if (mounted && stored != null && changes == _keyChanges) {
        state = _next(key: () => stored);
      }
    } catch (_) {
      // Saat, uygulaması açılınca yeniden bildirir.
    }
  }

  /// Saatten haber geldi: anahtarının geçerliliği [dates], anahtarı yoksa `null`.
  void _rememberKey(CertificateDates? dates) {
    _keyChanges++;
    final record = dates == null ? null : WatchKeyRecord(dates, seenAt: _now());
    if (mounted) state = _next(key: () => record);
    unawaited(_storeKey(record));
  }

  Future<void> _storeKey(WatchKeyRecord? record) async {
    try {
      await saveKey(record);
    } catch (_) {
      // Uygulama yeniden açılınca saat yeniden bildirir.
    }
  }

  Future<void> _onRefreshRequest() async {
    try {
      await refreshVehicleData();
    } catch (_) {
      if (mounted) state = _next(notice: 'Araç verisi yenilenemedi.');
      return;
    }
    await sendInitialContext();
  }

  /// Saat, yenileme zamanı gelen sertifikası için yeniden isterse bellekteki eski
  /// kopya geri verilmez.
  bool _isDueForRenewal(String certificateBase64) =>
      _datesOf(certificateBase64)?.needsRenewal(_now()) ?? false;

  static CertificateDates? _datesOf(String certificateBase64) =>
      CertificateDates.read(base64Decode(certificateBase64));

  /// Klima durumunu açık olan saat uygulamasına yollar. Saat kapalıysa durum
  /// bir sonraki `initialContext` ile gider.
  Future<void> sendClimate(Map<String, dynamic> climate) async {
    final caps = await _safeCapabilities();
    if (!mounted || !caps.canSendMessage) return;
    try {
      await transport.sendMessage(
        WatchMessage(type: WatchMessageType.climate, climate: climate),
      );
    } catch (_) {
      // Saat ekranı yanıt gelmezse isteği kendisi başarısız sayar.
    }
  }

  Future<void> _onJwtRequest() async {
    if (!state.canSendMessage) return;
    final WatchSessionPayload? session;
    try {
      session = await loadSession();
    } catch (_) {
      return;
    }
    if (session?.jwtData == null) return;
    await _sendSafe(
      WatchMessage(
        type: WatchMessageType.jwt,
        accountId: session?.accountId,
        jwtData: session?.jwtData,
      ),
    );
  }

  Future<void> _sendSafe(WatchMessage message) async {
    try {
      await transport.sendMessage(message);
    } catch (_) {
      if (mounted) state = _next(notice: 'Saatle iletişim kurulamadı.');
    }
  }

  /// Oturum kapanışında saate signOutContext yollar; paylaşım durumunu
  /// sıfırlar. Token/sertifika değerleri state'e yazılmaz.
  Future<void> signOut() async {
    _lastCertificate = null;
    _keyChanges++;
    if (state.canUpdateContext) {
      try {
        await transport.updateApplicationContext(
          const WatchMessage(type: WatchMessageType.signOutContext),
        );
      } catch (_) {
        // En iyi çaba: çıkışı engelleme.
      }
    }
    if (mounted) {
      state = _next(
        initialized: state.initialized,
        capabilities: state.capabilities,
        sharePhase: state.capabilities.supported && state.capabilities.paired
            ? WatchSharePhase.awaitingWatchKey
            : WatchSharePhase.idle,
        busy: false,
        key: () => null,
      );
    }
  }

  /// Araç hesaptan kaldırıldığında/saat verisi temizlenirken kullanılır.
  Future<void> deleteCarData() async {
    if (!state.canSendMessage) return;
    await _sendSafe(const WatchMessage(type: WatchMessageType.deleteCarData));
    _rememberKey(null);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    super.dispose();
  }
}
