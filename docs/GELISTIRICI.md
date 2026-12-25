# Geliştirici rehberi

Bu repo iki şekilde kullanılabilir: uygulamayı olduğu gibi derleyip değiştirmek veya içindeki bilgiyle kendi uygulamanızı yazmak. Kod [MIT](../LICENSE) lisanslıdır; ticari kullanım dahil serbesttir, lisans metnini korumanız yeterlidir.

## Nereden başlamalı

| Yapmak istediğiniz | Okuyun |
|---|---|
| Uygulamayı derlemek | [README](../README.md#derleme) |
| Sunucu bilgilerinin nasıl verildiğini anlamak | [API-DOSYASI.md](API-DOSYASI.md) |
| Araç verisi okuyan bir uygulama, web paneli veya ev otomasyonu | [BULUT.md](BULUT.md) |
| Telefonla kilit açan bir uygulama | [DIJITAL-ANAHTAR.md](DIJITAL-ANAHTAR.md), sonra [BLUETOOTH.md](BLUETOOTH.md) |
| Apple Watch veya Wear OS uygulaması | [SAAT.md](SAAT.md) |
| Ana ekran widget'ı veya saat kadranı | [WIDGETLAR.md](WIDGETLAR.md) |
| iPhone ve Apple Watch derlemesi | [IOS.md](IOS.md) |

En kolay başlangıç yalnızca veri okuyan bir uygulamadır: giriş, `vehicleList` ve `vehicleInfo` yeterlidir ve araçta hiçbir şeyi değiştirmez.

**Bu repoda olmayan tek şey sunucu bilgileridir.** Bulutu kullanan her özellik için kendi API dosyanızın olması gerekir. Bu dosyayı veya içindeki adresleri istemek için hata kaydı açmayın.

## Mimari

```mermaid
flowchart TD
    UI[Ekranlar: ui, widgets] --> Cloud[cloud: araç bulutu]
    UI --> Link[vehicle_link: bağlantı akışı]
    UI --> Setup[key_setup: anahtar kurulumu]
    Setup --> DK[digitalkey: sertifika]
    Setup --> Link
    Link --> BLE[ble: araç protokolü]
    DK --> Cloud
    DK --> SK[secure_key: telefonun anahtar deposu]
    BLE -. imza işlevi .-> SK
    Cloud --> Auth[auth: oturum]
    Cloud --> API[core: API dosyası]
    Auth --> API
    BG[background: arka plan] --> Cloud
    BG --> N[notifications, home_widget]
    Watch[watch: saat oturumu] --> Cloud
    Watch --> DK
    Watch -. mesajlar .-> Apps[ios/OpenTo66Watch ve wear: saat uygulamaları]
```

Modüller birbirine [main.dart](../lib/main.dart) içindeki `buildWiringOverrides()` ile bağlanır. `ble/` buluttan ve anahtar deposundan habersizdir: imzalama ve sertifika dışarıdan işlev olarak verilir. Bu yüzden tek başına alınıp kullanılabilir.

Durum yönetimi Riverpod, gezinme go_router iledir.

## Kodu kendi Flutter uygulamanızda kullanmak

| Almak istediğiniz | Kopyalayın |
|---|---|
| Araç Bluetooth protokolü | `lib/src/ble/` (`smart_access_providers.dart` hariç) ve `lib/src/core/` |
| Güvenli anahtar | `lib/src/secure_key/` ve `lib/src/core/`, Android ve iOS'taki `SmartAccessKeyPlugin` dosyaları |
| Giriş ve araç verisi | `lib/src/auth/`, `lib/src/cloud/`, `lib/src/core/` |
| Saatle konuşma | `lib/src/watch/` (`watch_providers.dart` ve `watch_wake.dart` hariç) ile `cloud/`, `digitalkey/`, `offline/`, `secure_key/` ve `core/`; Android'de `WatchInbox` ve `WatchListenerService`, iOS'ta `WatchInbox` |
| Araç Bluetooth protokolü, Swift | `ios/OpenTo66Watch/Core/` (bağımsız Swift paketi) |
| Araç Bluetooth protokolü, Kotlin | `wear/core/` (Android'siz Kotlin modülü) |

Dart modülleri sunucu ve Bluetooth bilgisini `ApiProfile.active` üzerinden okur. Önce bir [API dosyası](API-DOSYASI.md) yükleyin: `ApiProfile.active = ApiProfile.parse(json)`. Swift ve Kotlin paketleri dosyayı okumaz; Bluetooth bilgisini `SmartAccessController`'a `CarBluetooth` olarak siz verirsiniz.

Bluetooth katmanının en küçük kullanımı:

```dart
Future<void> kilidiAc({
  required Future<Uint8List> Function(Uint8List veri) imzala,
  required Future<Uint8List> Function() sertifika,
}) async {
  final arac = SmartAccessController(
    transport: ReactiveBleTransport(),
    signer: imzala, // 64 bayt ham r‖s döndürmeli
    flags: () => const FeatureFlags(),
    appCertificateProvider: sertifika, // 247 bayt
  );
  try {
    await arac.connectWithRetry();
    await arac.sendCommand(
      CarCommand.doorOpen,
      approval: const CommandApproval(
        userConfirmed: true,
        safeConditionConfirmed: true,
      ),
    );
  } finally {
    await arac.dispose();
  }
}
```

Telefon araçla önceden eşleşmiş olmalıdır. Eşleştirmeyi de içeren tam akış: [vehicle_link.dart](../lib/src/ui/vehicle_link.dart).

## Başka bir dilde yazmak

[BLUETOOTH.md](BLUETOOTH.md#örnek-baytlar) ve [BULUT.md](BULUT.md#klima) içindeki örnek baytlarla başlayın; bunlar her test çalıştığında kodla karşılaştırılır. Daha fazlası için testler ([test/ble/](../test/ble/), [test/cloud/](../test/cloud/)) çalışan birer örnektir.

## Araç olmadan geliştirmek

Testler gerçek araca, sunucuya veya telefona ihtiyaç duymaz.

- Sahte araç: [test/ble/support/harness.dart](../test/ble/support/harness.dart) el sıkışmayı ve komut döngüsünü oynatır.
- Sahte Bluetooth aracı: [araba.py](../wear/tools/sahte-araba/araba.py), Android emülatörüne gerçek bir cihaz gibi yayın yapar.
- Saat uygulamaları: [SAAT.md](SAAT.md#araç-olmadan-denemek).
- Sahte API dosyası: bütün testler [api-ornek.json](api-ornek.json) ile çalışır.
- Ekranlar: `flutter test --update-goldens test/ui/screenshot_test.dart` her ekranın görüntüsünü `test/ui/goldens/` altına yazar.

## Uyulması gereken kurallar

Bunlar kodda zorunlu tutulur veya testlerle denetlenir. Kendi uygulamanızda da öneririz.

1. **Araç komutu yalnızca kullanıcının dokunuşuyla gider.** Zamanlayıcı, arka plan işi veya otomatik yineleme araç komutu göndermez. Saatten gelen klima isteği kapalı telefonu uyandırabilir; o da saatteki tek bir dokunuşun sonucudur ve bir kez gönderilir.
2. **Sonucu belirsiz komut yinelenmez.** Yanıt gelmeyen "bagajı aç" komutu uygulanmış olabilir.
3. **İmzası doğrulanmayan araç verisi kullanılmaz.**
4. **Özel anahtar güvenli depodan çıkmaz.** Yazılımda tutulan yedek anahtar yoktur.
5. **Widget araca komut göndermez;** yalnızca gösterir ve uygulamayı açar.
6. **Şasi numarası, plaka, konum, oturum ve sertifika kayda yazılmaz.** Testlerde yalnızca uydurma veri kullanılır.
7. **Cihaz veya sunucu denetimleri aşılmaya çalışılmaz.**

## Ad ve marka

Uygulamanızı araç üreticisinin resmi uygulaması gibi göstermeyin; adını, logosunu ve araç görsellerini kullanmayın. openTO66 da bu nedenle kendi çizdiği araçları kullanır.
