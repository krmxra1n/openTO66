import Flutter
import UIKit
import WatchConnectivity
import os

/// Saatten gelen mesajların gelen kutusu.
///
/// Uygulama kapalıyken saatten bir düğmeye basılınca iOS uygulamayı arka planda
/// açar ve mesajı hemen teslim eder. `watch_connectivity` eklentisi ise Dart
/// tarafı dinlemeye başlayana kadar gelen mesajı atar; oturumun yüklenmesi bir
/// iki saniye sürdüğü için saatin ilk isteği kayboluyordu. Burada mesaj saklanır
/// ve Dart "dinliyorum" deyince eklentiye verilir (lib/src/watch/watch_inbox.dart).
///
/// iOS uygulamayı ekransız açtıysa Flutter motoru da yoktur. O zaman yalnızca saat
/// isteğini işleyen küçük bir motor açılır (`watchWakeMain`); ekran açılınca kapanır.
///
/// Mesaj içeriği loglanmaz. Bütün durum ana iş parçacığında değişir.
final class WatchInbox: NSObject, WCSessionDelegate {
  static let shared = WatchInbox()

  /// Saat ekranı 30 sn yanıt bekler. Daha eski istek uygulanmaz: kullanıcı
  /// "olmadı" yazısını görmüştür, klima sonradan kendiliğinden açılmamalıdır.
  private static let messageLifetime: TimeInterval = 25
  /// Ekranın ve motorunun kendiliğinden açılması için tanınan süre.
  private static let sceneGrace: TimeInterval = 2
  /// iOS arka plandaki uygulamaya yaklaşık 30 sn verir. Süre sonuna kadar uyanık
  /// kalınır ki aracın komutu uyguladığı da saate bildirilebilsin.
  private static let workTime: TimeInterval = 26

  private struct Message {
    let body: [String: Any]
    let receivedAt: Date
  }

  private let log = Logger(subsystem: "dev.opento66", category: "saat")
  private var waiting: [Message] = []
  private var plugin: WCSessionDelegate?
  private var channel: FlutterMethodChannel?
  private var isListening = false
  private var engine: FlutterEngine?
  private var work = UIBackgroundTaskIdentifier.invalid

  /// `didFinishLaunching` içinde çağrılır: iOS uygulamayı saat mesajı için
  /// açtıysa mesaj, oturum etkinleşir etkinleşmez gelir.
  func start() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  /// Eklenti, ilk kaydında oturumun temsilcisi olarak kendini yazar; araya
  /// yeniden girilir. Eklentiler bir motora kaydedildikten sonra çağrılır.
  func reclaim() {
    guard WCSession.isSupported() else { return }
    if let current = WCSession.default.delegate, current !== self { plugin = current }
    WCSession.default.delegate = self
  }

  /// Uygulamanın kendi (ekranlı) motoru hazır.
  func attach(to messenger: FlutterBinaryMessenger) {
    log.info("Uygulamanın motoru hazır.")
    closeOwnEngine()
    connect(to: messenger)
  }

  // MARK: - Dart tarafı

  private func connect(to messenger: FlutterBinaryMessenger) {
    reclaim()
    isListening = false
    let channel = FlutterMethodChannel(
      name: "dev.opento66/watch_inbox", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "hasMessages":
        self.dropExpired()
        result(!self.waiting.isEmpty)
      case "setListening":
        self.isListening = call.arguments as? Bool ?? false
        self.log.info("Uygulama saati dinliyor: \(self.isListening)")
        self.deliver()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private func receive(_ body: [String: Any]) {
    stayAwake()
    waiting.append(Message(body: body, receivedAt: Date()))
    if isListening {
      deliver()
    } else if let channel = channel {
      log.info("Saat mesajı bekletiliyor; uygulama henüz dinlemiyor.")
      channel.invokeMethod("waiting", arguments: nil)
    } else {
      log.info("Saat mesajı bekletiliyor; uygulama ekransız açıldı.")
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.sceneGrace) { [weak self] in
        self?.openOwnEngineIfNeeded()
      }
    }
  }

  private func deliver() {
    guard isListening, let plugin = plugin else { return }
    dropExpired()
    let messages = waiting
    waiting.removeAll()
    if !messages.isEmpty { log.info("Saat mesajı teslim edildi: \(messages.count)") }
    for message in messages {
      plugin.session?(WCSession.default, didReceiveMessage: message.body)
    }
  }

  private func dropExpired() {
    let limit = Date().addingTimeInterval(-Self.messageLifetime)
    waiting.removeAll { $0.receivedAt < limit }
  }

  // MARK: - Ekransız motor

  private func openOwnEngineIfNeeded() {
    dropExpired()
    guard channel == nil, !waiting.isEmpty else { return }
    let engine = FlutterEngine(name: "saat", project: nil, allowHeadlessExecution: true)
    guard engine.run(withEntrypoint: "watchWakeMain") else {
      log.error("Saat isteği için motor açılamadı.")
      return
    }
    log.info("Saat isteği için ekransız motor açıldı.")
    GeneratedPluginRegistrant.register(with: engine)
    if let registrar = engine.registrar(forPlugin: "SmartAccessKeyPlugin") {
      SmartAccessKeyPlugin.register(with: registrar)
    }
    self.engine = engine
    connect(to: engine.binaryMessenger)
  }

  private func closeOwnEngine() {
    guard let engine = engine else { return }
    channel = nil
    isListening = false
    self.engine = nil
    engine.destroyContext()
  }

  // MARK: - Arka plan süresi

  private func stayAwake() {
    guard UIApplication.shared.applicationState != .active else { return }
    let previous = work
    work = UIApplication.shared.beginBackgroundTask(withName: "saat") { [weak self] in
      self?.sleep()
    }
    if previous != .invalid { UIApplication.shared.endBackgroundTask(previous) }
    let current = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.workTime) { [weak self] in
      // Bu arada yeni mesaj geldiyse süre onunla uzamıştır.
      if self?.work == current { self?.sleep() }
    }
  }

  private func sleep() {
    closeOwnEngine()
    guard work != .invalid else { return }
    UIApplication.shared.endBackgroundTask(work)
    work = .invalid
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    log.info(
      "Saat oturumu: eşli \(session.isPaired), uygulaması kurulu \(session.isWatchAppInstalled), erişilebilir \(session.isReachable)"
    )
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) { session.activate() }

  /// Saat uygulaması bu sırada kuruldu: daha önce yollanamayan oturum gitsin.
  func sessionWatchStateDidChange(_ session: WCSession) {
    guard session.isWatchAppInstalled else { return }
    DispatchQueue.main.async { self.channel?.invokeMethod("installed", arguments: nil) }
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    DispatchQueue.main.async { self.receive(message) }
  }

  func session(
    _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
  ) {
    DispatchQueue.main.async {
      self.plugin?.session?(session, didReceiveApplicationContext: applicationContext)
    }
  }

  #if DEBUG
    /// Sunucudaki uçtan uca test ekransız açılışı da denesin diye: uygulamanın
    /// kendi motoruna eklenti kaydedilmez, yani o motor hiç yokmuş gibi olur.
    static let forcesOwnEngine = UserDefaults.standard.bool(forKey: "saatEkransizMotor")
  #endif
}
