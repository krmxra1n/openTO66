# openTO66

Elektrikli aracınız için resmi olmayan, açık kaynaklı mobil uygulama. Flutter ile yazıldı.

*An unofficial, open-source Flutter client for a connected electric car: live status, charging, climate, trip log, home screen widgets, a Bluetooth digital key, and companion apps for Apple Watch and Wear OS. The interface and docs are in Turkish.*

Bu proje araç üreticisiyle bağlantılı değildir; üretici tarafından onaylanmamış ve desteklenmemektedir. Yalnızca kendi hesabınız ve kendi aracınızla kullanın.

**Bu repo sunucu bilgisi içermez.** Uygulamanın çalışması için telefonda bir API dosyası eklenmelidir: [API dosyası](#api-dosyası).

Durum: **alfa**. Neyin denendiğini [Durum](#durum) bölümünde görebilirsiniz.

<p>
  <img src="test/ui/goldens/home_connected_light.png" width="24%" alt="Ana ekran, açık tema">
  <img src="test/ui/goldens/home_connected_dark.png" width="24%" alt="Ana ekran, koyu tema">
  <img src="test/ui/goldens/charging_light.png" width="24%" alt="Şarj ekranı">
  <img src="test/ui/goldens/smart_access_connected_dark.png" width="24%" alt="Dijital anahtar ekranı">
</p>

<p>
  <img src="docs/saat-ana.png" width="18%" alt="Saat, ana ekran">
  <img src="docs/saat-anahtar.png" width="18%" alt="Saat, araç anahtarı">
  <img src="docs/saat-klima.png" width="18%" alt="Saat, klima">
</p>

Görüntülerdeki bütün veriler uydurmadır.

## Özellikler

- **Araç durumu:** batarya, tahmini menzil, toplam kilometre, lastik basıncı, sıcaklık ve son veri zamanı; aracı haritada bulma
- **Şarj:** tahmini güç, kalan süre, bitiş saati, oturum geçmişi ve kesinti uyarısı
- **Klima:** telefondan veya saatten uzaktan açma, kapatma ve sıcaklık ayarı
- **Dijital anahtar:** Bluetooth ile kilit, bagaj ve çalıştırma. Uygulama açılınca daha önce bağlanılan araca kendiliğinden bağlanır (Ayarlar'dan kapatılabilir). Kurulumdan sonra internetsiz çalışacak şekilde yazıldı, süresi dolmadan kendiliğinden yenilenir
- **Akıllı saat:** Apple Watch ve Wear OS uygulaması. Saat kendi anahtarıyla araca doğrudan bağlanır; kurulumdan sonra bunun için telefon veya internet gerekmez. Batarya, klima ve lastikleri gösterir, kadrana kısayol ekler, kapalı telefon uygulamasını uyandırabilir
- **Sürüşler:** haftalık, aylık ve yıllık sürüş günlüğü; aylık içgörüler, geçen ay ve topluluk karşılaştırması
- **Servis durumu:** açık iş emirleri, ilerleme ve servis geçmişi
- **Destek kayıtları:** destek taleplerinin durumu ve geçmişi
- **Rota:** harita uygulamasındaki **Paylaş** menüsünden hedefi doğrudan araca gönderme (Android), bağlantı yapıştırma
- **Ana ekran widget'ları:** araç, batarya halkası, şarj, klima, lastikler ve kısayollar
- **Bildirimler:** şarj, düşük batarya ve güncelleme uyarıları
- Açık ve koyu tema

## API dosyası

Sunucu adresleri, servis yolları ve istemci kimliği kaynak kodda yer almaz. Uygulama bunları sizin eklediğiniz bir JSON dosyasından okur.

1. Dosyayı telefona kopyalayın.
2. Giriş ekranında **API dosyası ekle**'ye dokunun. Daha sonra **Ayarlar > API** sayfasından değiştirebilirsiniz.
3. Dosyayı seçin, gösterilen adresleri kontrol edip onaylayın.
4. Giriş yapın.

Dosyada `bluetooth` bölümü yoksa telefonun ve saatin dijital anahtarı çalışmaz. Eski bir dosya kullanıyorsanız günceliyle değiştirin.

Dosya, giriş sayfasını ve oturum bilgisinin gideceği sunucuları belirler; yalnızca güvendiğiniz bir dosyayı ekleyin. Dosyanın biçimi: [docs/API-DOSYASI.md](docs/API-DOSYASI.md)

## Durum

| Bölüm | Durum |
|---|---|
| Giriş, araç durumu, sürüş günlüğü | Önceki sürümde gerçek hesapla denendi |
| Dijital anahtarın kurulumu ve araca ilk bağlantı | Gerçek iPhone ve araçla çalıştı |
| API dosyasıyla çalışma | Gerçek hesapla denendi |
| Sürüş içgörüleri, servis durumu, destek kayıtları | Önceki sürümde gerçek hesapla denendi |
| Klima, bildirimler, Android widget'ları | Otomatik testlerden geçti |
| iPhone widget'ları | Önceki sürümde gerçek iPhone'da çalıştı |
| Apple Watch uygulaması | Gerçek saat ve araçla çalıştı |
| Saatle telefonun aynı anda bağlı olması | Gerçek araçta çalıştı |
| Bozulan Bluetooth eşleşmesini tanıma (iPhone, Apple Watch) | Otomatik testlerden geçti, **gerçek cihazda denenmedi** |
| Wear OS uygulaması | Emülatörde sahte araçla denendi, **gerçek saatte denenmedi** |
| Kapalı telefonu saatten uyandırma | Önceki sürümde simülatör ve emülatörde denendi, **gerçek cihazda denenmedi** |
| Saatin telefon ve internet olmadan çalışması | Otomatik testlerden geçti, **araçta doğrulanmadı** |
| Anahtarın kendiliğinden yenilenmesi | Otomatik testlerden geçti, **araçta doğrulanmadı** |
| iPhone'un araca kendiliğinden bağlanması | Önceki sürümde gerçek iPhone ve araçla çalıştı |
| Araca rota gönderme | Otomatik testlerden geçti, **araçta doğrulanmadı** |
| Telefondan Bluetooth ile kilit açma, kilitleme, bagaj ve çalıştırma | Gerçek iPhone ve araçla çalıştı |
| Uzun süre park etmiş (uykudaki) araca bağlanma | Bir denemede telefon da saat de bağlanamadı, **nedeni bilinmiyor** |
| İnternetsiz dijital anahtar | Otomatik testlerden geçti, **araçta doğrulanmadı** |
| Android | Android 7 ve üstü hedeflenir |
| iOS | iOS 15 ve üstü hedeflenir. Gerçek iPhone'da çalıştı. iOS 15'e kurarken [ek bir adım](docs/IOS.md#ios-15e-kurulum-hatası) gerekebilir |

## Kullanmadan önce

- **Dijital anahtar kurulumu aracın anahtar kaydını değiştirir.** Diğer telefonlardaki dijital anahtarlar geçersiz kalabilir. Fiziksel anahtarınız yanınızda olmadan denemeyin.
- **İlk eşleştirmede aracın ekranını da kullanın.** Telefon kodu beklerken araçta **Araç > Güvenlik > Erişim cihazı** bölümünü açıp **Bağlan**'a dokunun, sonra telefondaki pencereye kodu girin.
- Araç komutlarını yalnızca araç park halindeyken ve gözünüzün önündeyken deneyin.
- Kullanılan sunucu arayüzü resmi olarak belgelenmemiştir ve haber verilmeden değişebilir.

## Derleme

[Flutter](https://docs.flutter.dev/get-started/install) kararlı sürümü (Dart 3.13.3 veya üstü) ve Android SDK gerekir.

```bash
git clone https://github.com/krmxra1n/openTO66.git
cd openTO66
flutter pub get
flutter run
```

Telefona kurulacak APK:

```bash
flutter build apk --release --split-per-abi
```

Yayın derlemesi varsayılan olarak hata ayıklama anahtarıyla imzalanır. Dağıtacaksanız `android/app/build.gradle.kts` içinde kendi imza anahtarınızı tanımlayın. Bu depo hazır APK veya IPA paylaşmaz.

- **iPhone ve Apple Watch:** [docs/IOS.md](docs/IOS.md). Mac'iniz yoksa kendi forkunuzda [GitHub Actions ile](docs/IOS.md#mac-olmadan-derlemek) derleyebilirsiniz.
- **Wear OS:** [wear/README.md](wear/README.md). Telefon uygulamasından ayrı kurulur; aynı imzayı taşımalıdır.

## Kendi uygulamanızı yapın

Kodu ve belgeleri kendi uygulamanız için kullanabilirsiniz. Başlangıç noktası: **[Geliştirici rehberi](docs/GELISTIRICI.md)**

| Belge | Konu |
|---|---|
| [Geliştirici rehberi](docs/GELISTIRICI.md) | Mimari, hangi modülün nasıl alınacağı, araçsız geliştirme |
| [Bluetooth protokolü](docs/BLUETOOTH.md) | El sıkışma, mesaj biçimleri, komutlar, örnek baytlar |
| [Dijital anahtar](docs/DIJITAL-ANAHTAR.md) | Anahtar üretimi, sertifika, kurulum sırası |
| [Bulut servisleri](docs/BULUT.md) | Giriş, araç verisi, klima, sürüşler, servis, destek, rota |
| [Akıllı saat](docs/SAAT.md) | Telefon ile saat arasındaki mesajlar ve kurallar |
| [Widget'lar](docs/WIDGETLAR.md) | Widget ve saat kadranı sözleşmesi |
| [iPhone ve Apple Watch](docs/IOS.md) | Derleme, imzalama, bilinen sorunlar |
| [API dosyası](docs/API-DOSYASI.md) | Sunucu bilgilerinin biçimi |

Belgelerdeki örnek baytlar testlerde kodla karşılaştırılır.

## Proje yapısı

```text
lib/src/
  auth/          Giriş (OAuth PKCE), oturum yenileme, güvenli saklama
  cloud/         Araç durumu, klima, sürüş günlüğü, rota ve güncelleme servisleri
  ble/           Bluetooth mesajları, imza doğrulama, komut akışı
  digitalkey/    Dijital anahtar kurulumu ve sertifika
  secure_key/    Android Keystore / iOS Secure Enclave köprüsü
  offline/       İnternetsiz kullanım için şifreli kasa
  charging/      Şarj tahmini ve oturum geçmişi
  background/    Arka plan izleme
  notifications/ Bildirimler
  home_widget/   Ana ekran widget'larının verisi
  watch/         Akıllı saatle konuşan telefon tarafı
  ui/ widgets/   Ekranlar ve ortak bileşenler
  core/          API dosyası ve ortak ayarlar
  router/ theme/ Gezinme ve tema

ios/OpenTo66Watch/    Apple Watch uygulaması ve kadranı
ios/OpenTo66Widget/   iPhone widget'ları
wear/                 Wear OS uygulaması
```

API dosyasını [api_profile.dart](lib/src/core/api_profile.dart) okur.

Araç çizimleri kodla üretilir ([car_painter.dart](lib/src/widgets/car_painter.dart)). Çizimi değiştirdikten sonra widget ve saat görsellerini yenileyin:

```bash
flutter test tool/render_cars_test.dart
```

## Test

```bash
flutter analyze
flutter test -x screenshot
```

Saat uygulamalarının çekirdekleri ayrı test edilir:

```bash
swift test --package-path ios/OpenTo66Watch/Core   # Mac veya Linux
cd wear && ./gradlew :core:test
```

Ekran görüntüsü testleri Windows'ta üretilen görsellerle karşılaştırır. Arayüzü değiştirdiyseniz:

```bash
flutter test --update-goldens test/ui/screenshot_test.dart
```

## Gizlilik ve güvenlik

- Parolanız uygulamaya girilmez; giriş, üreticinin kendi sayfasında tarayıcıda yapılır. iOS 15.4 öncesinde aynı sayfa uygulama içi bir pencerede açılır; yazdıklarınız okunmaz.
- Oturum bilgisi ve internetsiz kullanım verisi telefonda ve eşli saatte şifreli saklanır.
- Özel anahtar telefonun veya saatin güvenli deposunda üretilir ve dışarı çıkarılamaz.
- Uygulamanın kendi sunucusu, analitiği veya reklamı yoktur.
- Hata bildirirken şasi numarası, plaka, konum, oturum anahtarı veya Bluetooth kaydı paylaşmayın.

## Katkı

Hata bildirimi, öneri, kod ve araç denemesi sonuçları açıktır. Nasıl yapılacağını [CONTRIBUTING.md](CONTRIBUTING.md) anlatır.

- Sorular ve fikirler: [Discussions](https://github.com/krmxra1n/openTO66/discussions)
- Hatalar ve öneriler: [Issues](https://github.com/krmxra1n/openTO66/issues/new/choose)
- Güvenlik açıkları: [SECURITY.md](SECURITY.md). Herkese açık konu açmayın.

Gerçek API dosyasını, sunucu adresini veya yolunu hiçbir yerde paylaşmayın.

## Lisans

Kod [MIT](LICENSE) lisanslıdır. Inter yazı tipi [SIL Open Font License](assets/fonts/OFL.txt) ile dağıtılır.
