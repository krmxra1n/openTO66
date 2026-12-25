# openTO66 Saat (Wear OS)

openTO66'nın Wear OS uygulaması (Kotlin, Compose, Wear OS 3 / Android 11 ve üstü). Davranışı ve ekranları [Apple Watch uygulamasıyla](../ios/OpenTo66Watch/README.md) aynıdır. Telefonla konuştuğu mesajlar ve ortak kurallar: [docs/SAAT.md](../docs/SAAT.md).

## Özellikler

- **Kendiliğinden bağlanır.** Uygulama açılınca aracı bulur, koparsa yeniden bağlanır. "Yakınken bağlan" açıksa uygulama kapalıyken de araç menzile girince bağlanır (`CarLinkService`, `connectedDevice` ön plan servisi).
- **Ana ekran:** çevrede batarya halkası, içeride araç, kilit durumu, yüzde ve menzil. Halkaya dokununca anahtar düğmeleri açılır; sağa kaydırınca klima, sola kaydırınca lastikler, aşağıda ayrıntılar ve ayarlar vardır.
- **Araç anahtarı:** kilidi aç, kilitle, bagajı aç ve kapat, çalıştır (1 sn basılı tutulur). Onay penceresi yoktur; dokunuş onaydır.
- **Klima** isteğini telefon gönderir.
- **Kadran:** "Batarya" ve "Araç anahtarı".
- **Anahtar** AndroidKeyStore'da üretilir ve saatten çıkmaz. Sertifika, süresinin dörtte biri geçince telefondan sessizce yenilenir.

## Derleme ve test

Komutlar bu klasörde çalıştırılır. JDK 17 veya üstü ve Android SDK 37 gerekir.

```bash
./gradlew :core:test
./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
```

Windows'ta `gradlew.bat` kullanın. "Unable to establish loopback connection" hatası çıkarsa kısa bir geçici klasör verin: `$env:JAVA_TOOL_OPTIONS='-Djdk.net.unixdomain.tmpdir=C:\tmp'`.

Ekran testleri çalışan bir Wear emülatörü ister:

```bash
bash app/src/androidTest/calistir.sh emulator-5554 ekranlar          # örnek araç
bash app/src/androidTest/calistir.sh emulator-5554 ekranlar radyo    # gerçek Bluetooth kodu
```

İkincisi için [araba.py](tools/sahte-araba/araba.py) çalışıyor olmalıdır (`pip install bumble==0.0.212 cryptography`). Emülatörün sanal Bluetooth'unda araç gibi yayın yapar, imzaları denetler ve gelen komutları `olay.txt` dosyasına yazar. `--eslesme` ile ilk bağlantıda 6 haneli kod ister; her deneme için yeni bir `--adres` verin.

Örnek oturum yalnızca debug derlemesindedir:

```bash
adb shell am start -S -n dev.opento66.app/dev.opento66.wear.MainActivity --ez demo true
```

## Uygulama kimliği

Saat ve telefon uygulaması **aynı** kimliği (`dev.opento66.app`) ve **aynı** imzayı taşımalıdır; yoksa iki uygulama birbirini göremez.

## Yapı

- `core/`: Android'siz çekirdek. `controller/WatchController` telefon oturumu, klima ve anahtar yenileme; `controller/CarLink` otomatik bağlantı ve komut; `ble/SmartAccessController` el sıkışma; `presentation/` ekran metinleri.
- `app/`: `WearRuntime`, `ui/` ekranlar, `transport/` Bluetooth ve telefon bağlantısı, `face/` kadran, servisler.
- `tools/sahte-araba/`: emülatör için sahte araç.
