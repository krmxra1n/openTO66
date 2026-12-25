# openTO66 Saat (Apple Watch)

openTO66'nın Apple Watch uygulaması: SwiftUI, WatchConnectivity, CoreBluetooth, Keychain ve Secure Enclave. Telefonla konuştuğu mesajlar ve ortak kurallar: [docs/SAAT.md](../../docs/SAAT.md). Derleme ve imzalama: [docs/IOS.md](../../docs/IOS.md).

## Yapı

- `Core/`: Apple arayüzlerinden bağımsız Swift paketi. `Protocol/` telefon mesajları, `Controller/` telefon oturumu ve `CarLink`, `BLE/` araç protokolü, `Presentation/` Türkçe metinler. Apple platformlarında dış bağımlılığı yoktur; Linux'ta `swift-crypto` kullanır.
- `App/Platform/`: Secure Enclave, Keychain, WatchConnectivity ve CoreBluetooth.
- `App/Views/`, `App/WatchRuntime.swift`: ekranlar ve bağımlılık grafiği.
- `Widget/`: kadran kısayolları.
- `AppTests/`: Keychain, imza, simge ve kadran çizimi testleri.
- `UITests/`: uygulamayı açıp örnek araçla bütün ekranları gezen testler. `telefonla.sh`, telefon uygulaması kapalıyken saatten gelen isteği dener.

`OpenTo66Watch.xcodeproj` yalnızca saati hızlı derlemek ve denemek içindir. Telefona giden sürüm `ios/Runner.xcodeproj` ile derlenir ve iPhone uygulamasının içine gömülür. `App/` veya `Widget/` altına eklenen her yeni dosya Runner projesine de eklenmelidir.

## Test

```bash
swift test --package-path Core --parallel         # Mac veya Linux
bash UITests/calistir.sh 11 /tmp/ekranlar 46mm    # watchOS sürümü, çıktı klasörü, ekran
```

Debug derlemede `OPENTO66_DEMO=1` örnek bir oturum açar ve radyo yerine `App/Debug/DemoCar` konuşur. Yayın derlemesinde bulunmaz.

## Ekranlar

- **Ana ekran:** batarya halkası, araç, menzil ve kilit durumu. Sağa kaydırınca klima, sola kaydırınca lastikler, aşağıda ayrıntılar ve ayarlar.
- **Halkaya dokununca:** kilidi aç, kilitle, bagaj, çalıştır. Onay penceresi yoktur; dokunuş onaydır. "Çalıştır" 1 saniye basılı tutulur.
- **Klima:** hedef, dijital taçla veya düğmelerle 16–30 °C arasında ayarlanır. İsteği telefon gönderir.
- **Kadran:** "Batarya" yüzdeyi ve menzili gösterir, "Araç anahtarı" doğrudan düğmeleri açar.

## Android'den farkları

- MTU isteği yoktur. Paket boyu, cevaplı yazma sınırından alınır ve 247 baytla sınırlanır; ATT MTU'yu aşan paketi CoreBluetooth böler.
- Uygulama arka plandayken telefon `sendMessage` ile ulaşamaz. Öne dönünce saklanan son bağlam yeniden okunur ve yarım kalan sertifika isteği yinelenir.
- Keychain uygulama silinince temizlenmez; yeni kurulumun ilk açılışında eski anahtar ve oturum silinir.
- Arka planda Bluetooth uyandırmasını watchOS sınırlar (Series 6 ve üstü, günde birkaç kez). Bu yüzden el sıkışmadan sonra durum bildirimi susturulur ve menzil kenarında en çok üç kez yeniden bağlanılır.

## watchOS tuzakları

- `TabView` sayfaları sabit olmalıdır. Seçili sayfanın önüne sonradan sayfa eklenince watchOS 11 bütün görünümü siyah bırakabiliyor.
- `iphone` simgesi saatte yoktur. Simgeler `Icon` içinde toplanır ve testte denetlenir.

## Bilinen açık noktalar

- Aracın kimliği ilk bağlantıda öğrenilir ve saklanır; o ilk bağlantıda araya girmeye karşı ek bir doğrulama yoktur.
- Aracın sertifikanın bitiş tarihini denetleyip denetlemediği bilinmiyor.
- Aracın susturulmuş bir bağlantıyı ne kadar açık tuttuğu bilinmiyor.
