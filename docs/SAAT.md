# Akıllı saat

İki saat uygulaması vardır ve davranışları aynıdır:

| Uygulama | Klasör | Dil |
|---|---|---|
| Apple Watch | [ios/OpenTo66Watch/](../ios/OpenTo66Watch/README.md) | Swift, SwiftUI |
| Wear OS | [wear/](../wear/README.md) | Kotlin, Compose |

Telefon tarafı [lib/src/watch/](../lib/src/watch/) içindedir. Bu belge üçünün ortak sözleşmesidir; biri değişirse diğerleri de değişir.

## Kim ne yapar

- **Saat araçla doğrudan konuşur.** Kilit, bagaj ve çalıştırma saatin kendi Bluetooth bağlantısıyla gider; telefonun yanda olması gerekmez.
- **Saat hiçbir sunucuya bağlanmaz.** Batarya, menzil ve klima durumunu telefon gönderir; klima komutunu da telefon iletir.
- **Saatin kendi anahtarı vardır.** Anahtar saatte üretilir ve saatten çıkmaz. Sertifikasını telefon alır.
- **Saatin kodunda araca özel Bluetooth bilgisi yoktur.** Telefon bunu kullanıcının [API dosyasından](API-DOSYASI.md) okuyup oturumla birlikte yollar.
- **Kurulumdan sonra telefon ve internet gerekmez.** Oturum, sertifika ve Bluetooth bilgisi saatte şifreli saklanır; saat yeniden açılsa da araca bunlarla bağlanır. Telefon yalnızca ilk kurulumda, çıkış yapıldıktan sonra, sertifika yenilenirken ve klima ile güncel batarya için gerekir.

```mermaid
sequenceDiagram
    participant S as Saat
    participant T as Telefon
    participant B as Sunucu
    participant A as Araç
    T->>S: initialContext (oturum, araç özeti, Bluetooth bilgisi)
    S->>S: Anahtar çiftini üret
    S->>T: watchPublishPubKey (açık anahtar)
    T->>B: Saat için sertifika iste
    B-->>T: Sertifika
    T->>S: watchCertShared
    S->>A: El sıkışma ve komutlar (Bluetooth)
```

## Mesajlar

Apple tarafında `WatchConnectivity`, Android tarafında Wear Data Layer kullanılır. Telefonda bunlar `watch_connectivity` eklentisiyle taşınır; Android'de gelen mesajları ve kuyruklu bağlamı `WatchInbox` üstlenir, çünkü eklentinin yazdığı bağlam dakikalarca gecikebilir. Her mesaj bir sözlüktür ve `type` alanı sayıdır.

| `type` | Ad | Yön |
|---|---|---|
| 0 | `initialContext` | Telefon → saat, kuyruklu |
| 1 | `signOutContext` | Telefon → saat, kuyruklu |
| 2 | `jwt` | Saat ister, telefon yanıtlar |
| 3 | `watchPublishPubKey` | Saat → telefon |
| 4 | `refreshDeviceInfo` | Saat → telefon |
| 5 | `watchCertShared` | Telefon → saat, hem anlık hem kuyruklu |
| 6 | `deleteCarData` | Saat ister, telefon yanıtlayınca silinir |
| 7–10 | `action1` … `action4` | Ayrılmış. Araç komutuna çevrilmez |
| 11 | `climate` | Saat → telefon istek, telefon → saat durum |

| Alan | İçerik |
|---|---|
| `accountId` | Hesap kimliği |
| `jwtData` | `accessToken`, `refreshToken`, `expiresAtMs`, `tokenType` |
| `vehicleData` | Araç özeti: batarya, menzil, enerji, sıcaklık, lastik, kilometre, klima ve `look` (seçili araç çizimi, ör. `suv_lacivert`) |
| `bluetooth` | `namePrefix`, `service`, `command`, `status`: API dosyasındaki `bluetooth` bölümü |
| `pubKey` | Saatin açık anahtarı, 130 onaltılık karakter |
| `certificateBase64` | 247 baytlık sertifika |
| `keyInfo` | Saatten, `refreshDeviceInfo` ile: `{issuedAtMs, expiresAtMs}`, saatteki anahtarın geçerliliği. Anahtar yoksa boş; sertifikanın kendisi yollanmaz |
| `climate` | İstek `{on, target}`, durum `{on?, target, pending?, failed?}`; hedef 16–30 °C |

Kurallar:

- Boş (`null`) alan hiçbir derinlikte gönderilmez. iOS, içinde tek bir `null` bulunan paketi bütünüyle reddeder. Alıcı eksik alanı "bilinmiyor" sayar.
- Bilinmeyen alan ve tür yok sayılır. Yeni alan eklenebilir, var olanın anlamı değişmez.
- Şasi numarası, plaka, araç adı ve konum saate gönderilmez.
- Oturum, anahtar ve sertifika kayda yazılmaz.
- `bluetooth` alanı yoksa veya bozuksa saat radyoyu hiç açmaz ve telefondaki API dosyasının güncellenmesini ister.

## Sertifika

Telefon, saatin açık anahtarını taşıyan kısa sertifikayı hazırlayıp araç sahibinin anahtarıyla imzalar ve sunucudan uygulama sertifikasını alır. Adımlar telefonunkiyle aynıdır: [DIJITAL-ANAHTAR.md](DIJITAL-ANAHTAR.md#saat-anahtarı).

- Gelen sertifikanın gerçekten bu saatin anahtarını taşıdığı hem telefonda hem saatte denetlenir.
- Telefon son sertifikayı sonraki `initialContext` mesajlarına da ekler. Kuyrukta yalnızca son mesaj kaldığı için sertifika böylece kaybolmaz.
- Süresinin dörtte biri geçince saat yenisini sessizce ister. Yenisi araçta bir kez çalışana kadar eskisi yedekte kalır.

## Telefon uygulaması kapalıyken

Saatten gelen istek telefon uygulamasını ekran açmadan uyandırır.

1. Eklenti, Dart dinlemeye başlamadan gelen mesajı atar. Bu yüzden mesajı önce [WatchInbox.swift](../ios/Runner/WatchInbox.swift) veya [WatchInbox.kt](../android/app/src/main/kotlin/dev/opento66/app/WatchInbox.kt) saklar ve uygulama hazır olunca verir.
2. Ekran yoksa yalnızca saat isteğini işleyen `watchWakeMain` çalışır ([watch_wake.dart](../lib/src/watch/watch_wake.dart)). API dosyasını ve oturumu yükler, son kullanılan aracı seçer.
3. 25 saniyeden eski istek uygulanmaz. Kullanıcı "olmadı" yazısını gördükten sonra klima kendiliğinden açılmamalıdır.

Android'de mesaj Dart'a yalnızca `WatchInbox` üzerinden gelir. Eklentinin akışı da dinlenseydi aynı komut araca iki kez gidebilirdi.

## Araç bağlantısı

Bağlantıyı `CarLink`, el sıkışmayı `SmartAccessController` yönetir. İki dilde de aynı adlarla bulunurlar. Bayt düzeyindeki protokol: [BLUETOOTH.md](BLUETOOTH.md).

- Uygulama açılınca araca kendiliğinden bağlanır, koparsa yeniden dener. Telefonun bağlı olması saati engellemez; ikisi aynı anda bağlı kalabilir.
- Araç eşleşme kaydını silmişse Apple Watch denemeyi bırakır ve saatin Bluetooth ayarlarından aracı kaldırmanızı ister. "Yeniden dene"ye dokununca kodu girmeniz için 45 saniye beklenir.
- "Yakınken bağlan" açıksa uygulama kapalıyken de araç menzile girince bağlanır; bu sırada durum bildirimi susturulur (pil).
- Komut yalnızca dokunuşla ve bir kez gider. Bağlantı kuruluyorsa beklenir; 20 saniye geçerse, ekrandan çıkılırsa veya anahtar ekranı kapanırsa gönderilmez.
- Kilit ve bagaj sonucu yalnızca aracın imzalı durumundan gösterilir. "Çalıştır" bir saniye basılı tutulur ve yalnızca isteğin iletildiği söylenir.
- Son bağlanılan araç hatırlanır; tarama başka bir aracı kabul etmez.

## Araç olmadan denemek

| Ne | Nasıl |
|---|---|
| Apple Watch çekirdeği | `swift test --package-path ios/OpenTo66Watch/Core` (Mac veya Linux) |
| Wear OS çekirdeği | `cd wear && ./gradlew :core:test` |
| Ekranlar | Debug derlemedeki örnek oturum: bir "demo araç" aynı protokolü konuşur |
| Gerçek Bluetooth kodu | [araba.py](../wear/tools/sahte-araba/araba.py), Wear emülatörüne araç gibi yayın yapar |
| Kapalı telefonu uyandırma | [telefonla.sh](../ios/OpenTo66Watch/UITests/telefonla.sh), eşli iPhone ve saat simülatörü |
