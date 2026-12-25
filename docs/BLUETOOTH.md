# Bluetooth protokolü

Araç ile telefon veya saat arasındaki Bluetooth Low Energy (BLE) konuşmasını anlatır. Hedef, bu belgeyle protokolü başka bir dilde de yazabilmenizdir. Repoda üç karşılığı vardır: Dart ([lib/src/ble/](../lib/src/ble/)), Swift ([Core/…/BLE/](../ios/OpenTo66Watch/Core/Sources/OpenTo66WatchCore/BLE/)) ve Kotlin ([core/…/ble/](../wear/core/src/main/kotlin/dev/opento66/wear/core/ble/)).

## Bilgilerin güvenilirliği

| İşaret | Anlamı |
|---|---|
| **Gözlendi** | Resmi uygulamanın Bluetooth trafiğinde bu biçimde görüldü |
| **Varsayım** | İncelemeden çıkarıldı, gerçek trafikle doğrulanmadı |

Aşağıda aksi yazmıyorsa bilgi gözlenmiştir. Bu protokol iPhone ve Apple Watch uygulamasıyla gerçek araçta çalıştı. Android telefon ve Wear OS tarafı yalnızca sahte araçla test edildi.

## Bağlantı

Aracın adı ve bağlantı kimlikleri bu repoda yoktur; [API dosyasının](API-DOSYASI.md) `bluetooth` bölümünden okunur.

| Değer | |
|---|---|
| Cihaz adı | `namePrefix` ile başlar |
| Servis | `service` |
| Komut karakteristiği | `command` |
| Durum karakteristiği | `status` |
| MTU | 247 |

1. Adı bu önekle başlayan cihazı tarayın. Servis UUID'siyle filtrelemeyin; reklam paketinde bulunduğu doğrulanmadı. iOS ve watchOS'ta daha önce bağlanılan cihaza, saklanan kimliğiyle taramadan bağlanılabilir.
2. Cihaz araçla eşleşmemişse eşleştirin. Kod, şasi numarasının **son 6 hanesidir** ve telefonun (saatte saatin) Bluetooth eşleştirme penceresine girilir. Telefonu ilk kez eşleştirirken aracın ekranında **Araç > Güvenlik > Erişim cihazı** bölümünden **Bağlan**'a da dokunulmalıdır. Telefon ve saat araçla ayrı ayrı eşleşir. Pencereyi işletim sistemi, korumalı bir karakteristiğe abone olununca açar. iOS eşleşme durumunu uygulamaya bildirmez; uygulama orada araca bir kez bağlandığını saklar ve kodu yeniden göstermez.
3. Bağlanın, servisleri bulun, MTU 247 isteyin.
4. Önce komut, sonra durum karakteristiğinin bildirimlerine abone olun.
5. El sıkışmayı yürütün.

Araç birden fazla cihaza aynı anda bağlanır: gerçek araçta saat bağlıyken telefondan kilit açıldı ve saat yeni durumu kendi bağlantısından gördü.

**Araç eşleşme kaydını silebilir.** Cihaz hâlâ eşleşmiş göründüğü için her deneme hemen kopar. iOS ve watchOS bunu `CBErrorDomain` 14 (`peerRemovedPairingInformation`) ile bildirir. Yeniden denemek işe yaramaz: cihazın Bluetooth ayarlarından aracı kaldırıp yeniden eşleştirin.

Bütün yazmalar cevaplı yazmadır (Write Request) ve komut karakteristiğine yapılır. ACK, mesajın geldiği karakteristiğe yazılır. Sertifikanın ilk bloğu 247 bayttır; ATT sınırını (244) aştığı için uzun yazma (Prepare/Execute) gerekir.

## Çerçeveler

İlk bayt mesaj numarasıdır. `0x10`–`0x1F` kısa mesaj (ILc), `0x21`–`0x2F` veri mesajıdır (HLc). Uzunluklar küçük-endian'dır.

### ILc: istek ve onay, 8 bayt

| Bayt | Alan |
|---|---|
| 0 | Mesaj numarası |
| 1 | Durum: `0` istek, `1` blok alındı, `2` mesaj tamamlandı |
| 2–3 | Onayda, alınan mesajın yük uzunluğu; istekte 0 |
| 4–7 | Akış alanı: uygulamanın `0x10` ve `0x13` isteklerinde 1, `0x11` isteğinde ve bütün onaylarında 0 |

### HLc: veri, 8 bayt başlık ve yük

Uygulamadan araca:

| Bayt | Alan |
|---|---|
| 0 | Mesaj numarası |
| 1 | Blok sırası (1'den başlar) |
| 2–3 | Bu bloktaki yük uzunluğu |
| 4–5 | Mesajın toplam uzunluğu |
| 6–7 | Toplam blok sayısı |

Bir blokta en çok `MTU - 8 = 239` bayt yük taşınır.

**Dikkat:** Araçtan gelen başlıkta 2–3 ile 4–5 alanlarının yer değiştirdiği düşünülüyor (**varsayım**). Gözlenen bütün araç mesajları tek blokluydu; tek blokta iki değer eşit olduğu için fark görünmez.

## Mesajlar

`‖` birleştirme demektir. İmzalar ECDSA P-256 / SHA-256, 64 bayt ham `r‖s` biçimindedir (DER değil). Açık anahtarlar 65 bayt `04‖X‖Y` biçimindedir.

| No | Yön | Uzunluk | Yük | İmzalanan bölge |
|---|---|---|---|---|
| `0x21` | uygulama → araç | 247 | Uygulama sertifikası ([ayrıntı](DIJITAL-ANAHTAR.md#sertifikalar)) | |
| `0x21` | araç → uygulama | 65 | Aracın açık anahtarı | |
| `0x22` | uygulama → araç | 74 | aracın sorusu (10) ‖ imza (64) | ilk 10 bayt |
| `0x22` | araç → uygulama | 80 | uygulamanın sorusu (10) ‖ sayaç (6) ‖ imza (64) | ilk 16 bayt |
| `0x23` | uygulama → araç | 82 | komut ve zaman (8) ‖ aracın sorusu (10) ‖ imza (64) | ilk 18 bayt |
| `0x26` | araç → uygulama | 85 | araç durumu (15) ‖ sayaç (6) ‖ imza (64) | ilk 21 bayt |
| `0x27` | iki yön | 10 | Rastgele soru (challenge) | |

İmzayı, açık kısmı uygulama sertifikasında bulunan anahtar atar: telefonda [sahiplik anahtarı](DIJITAL-ANAHTAR.md#telefondaki-iki-anahtar), saatte [saatin kendi anahtarı](DIJITAL-ANAHTAR.md#saat-anahtarı). İki anahtarla atılan imza da gerçek araçta kabul edildi.

## El sıkışma

```mermaid
sequenceDiagram
    participant U as Uygulama
    participant A as Araç
    A->>U: ILc 0x10 istek (sertifikanı gönder)
    U->>A: HLc 0x21 blok 1/2
    A->>U: ILc 0x10 durum 1
    U->>A: HLc 0x21 blok 2/2
    A->>U: ILc 0x10 durum 2
    U->>A: ILc 0x10 istek (anahtarını gönder)
    A->>U: HLc 0x21 aracın açık anahtarı
    U->>A: ILc 0x10 durum 2, uzunluk 65
    A->>U: HLc 0x27 aracın sorusu
    A->>U: ILc 0x11 istek (imzala)
    U->>A: HLc 0x22 imzalı yanıt
    A->>U: ILc 0x11 durum 2
    U->>A: HLc 0x27 uygulamanın sorusu
    U->>A: ILc 0x11 istek (imzala)
    A->>U: HLc 0x22 imzalı yanıt
    U->>A: ILc 0x11 durum 2, uzunluk 80
    A->>U: HLc 0x26 imzalı araç durumu
    U->>A: ILc 0x14 durum 2, uzunluk 85
```

- Sertifikayı araç istemeden göndermeyin. Her bloktan sonra aracın yanıtını bekleyin.
- Aracın açık anahtarını ilk bağlantıda öğrenip saklayabilirsiniz. Sonraki bağlantıda farklı bir anahtar gelirse bağlantıyı kesin.
- Aracın `0x22` imzasını ve içindeki sorunun sizin gönderdiğiniz soru olduğunu doğrulayın.
- `0x26` ancak imzası geçerliyse ve sayacı son kabul edilenden büyükse kabul edilir. Reddedilen mesaja onay yazmayın.

Bağlantı, en az bir `0x26` doğrulandığında komuta hazırdır. Saat uygulamaları ek olarak aracın `0x22` imzasını da şart koşar; kendi kodunuzda da öneririz. Araç bağlı kaldıkça yaklaşık 0,8 saniyede bir yeni durum yollar.

## Komut gönderme

```mermaid
sequenceDiagram
    participant U as Uygulama
    participant A as Araç
    U->>A: ILc 0x13 istek (komut izni)
    A->>U: HLc 0x27 yeni soru
    U->>A: HLc 0x23 imzalı komut
    A->>U: ILc 0x12 durum 2, uzunluk 82
```

| Komut | Bayt |
|---|---|
| Kilitle | `0x01` |
| Kilidi aç | `0x02` |
| Bagajı aç | `0x04` |
| Bagajı kapat | `0x05` |
| Çalıştır | `0x0E` |

Komut ve zaman alanı: komut (1) ‖ yıl (2, **büyük-endian**) ‖ ay ‖ gün ‖ saat ‖ dakika ‖ saniye. Zaman **UTC**'dir.

- Her komut yeni bir soru ister; eski soruyu yeniden kullanmayın.
- `0x12` onayı komutun alındığını gösterir, uygulandığını göstermez.
- Onay gelmezse sonuç belirsizdir. Komutu kendiliğinden yinelemeyin; kullanıcı araca bakıp karar versin.
- Aracı durduran bir komut bilinmiyor.

## Araç durumu

`0x26` içindeki 15 bayt sırasıyla: çalıştırılabilir, menzilde, kilit, sürücü kapısı, ön yolcu kapısı, arka sol kapı, arka sağ kapı, bagaj, dört cam (ön sol, ön sağ, arka sol, arka sağ), bagaj açılabilir, camlar kullanılabilir, araç durumu.

| Alan | Değer | |
|---|---|---|
| Kilit | 1 kilitli, 2 açık | Gözlendi |
| Bagaj | 0 kapalı, 1 açık | Gözlendi |
| Cam | 0 kapalı, 200 tam açık | Ön sağ camda gözlendi |
| Kapılar | 0 kapalı | **Varsayım** |

Diğer değerlerin anlamı bilinmiyor; önemli bir kararı bunlara bağlamayın. Komuttan sonra kilit yaklaşık 1,5 saniyede, bagajın kapanması 6 saniyede bu mesajda görünür.

## Örnek baytlar

Kendi kodunuzu bu değerlerle sınayabilirsiniz. Hepsi uydurmadır ve [doc_examples_test.dart](../test/docs/doc_examples_test.dart) tarafından uygulamanın kodundan doğrulanır.

| Ne | Baytlar |
|---|---|
| Komut izni isteği (`0x13`) | `13 00 00 00 01 00 00 00` |
| İmza isteği (`0x11`) | `11 00 00 00 00 00 00 00` |
| 85 baytlık durum için onay (`0x14`) | `14 02 55 00 00 00 00 00` |
| Sertifika, blok 1 başlığı | `21 01 ef 00 f7 00 02 00` |
| Sertifika, blok 2 başlığı | `21 02 08 00 f7 00 02 00` |
| Komut mesajı başlığı | `23 01 52 00 52 00 01 00` |
| Kilitle, 2 Ocak 2026 03:04:05 UTC | `01 07 ea 01 02 03 04 05` |

İmzalı tam mesaj örnekleri: [protocol_vectors.dart](../test/ble/support/protocol_vectors.dart) ve [messages_test.dart](../test/ble/messages_test.dart).

## Bilinmeyenler

- `0x24` (eşleşme silme) ve `0x25` (kalibrasyon) mesajlarının içeriği
- Araç durumundaki kapı alanlarının ve son üç baytın kesin anlamı
- Araçtan gelen çok bloklu mesajların başlık düzeni
- Sayacın araç yeniden başlayınca sıfırlanıp sıfırlanmadığı
