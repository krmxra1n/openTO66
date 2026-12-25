# Dijital anahtar

Telefonun araç anahtarı olabilmesi için iki şey gerekir: telefonda üretilen bir anahtar çifti ve bu anahtar için sunucudan alınan sertifika. Kod: [lib/src/digitalkey/](../lib/src/digitalkey/) ve [lib/src/secure_key/](../lib/src/secure_key/).

Sunucu adımları gerçek hesapla denendi. Telefon ve saat için alınan sertifikalarla gerçek araca bağlanıldı (iPhone ve Apple Watch).

> **Bu akış aracın anahtar kaydını değiştirir.** Diğer telefonlardaki dijital anahtarlar, resmi uygulamadaki anahtar dahil, geçersiz kalabilir ve geri almak mümkün olmayabilir. Yalnızca kendi aracınızda, fiziksel anahtar yanınızdayken deneyin. Kendi uygulamanızda kullanıcıdan bunu açıklayan bir onay alın.

## Telefondaki iki anahtar

İkisi de P-256 anahtarıdır, telefonun güvenli deposunda üretilir ve özel kısmı dışarı çıkmaz.

| Anahtar | Kapsamı | Kullanıldığı yer |
|---|---|---|
| Telefon anahtarı (`PhoneKey`) | Telefon başına bir tane | Sunucu sorgularında `phonePublicKey` |
| Sahiplik anahtarı (owner) | Araç başına bir tane | Aracı hesaba bağlama, kısa sertifika, Bluetooth imzaları |

- Android: Android Keystore; destekleyen cihazda StrongBox
- iOS: Secure Enclave
- Var olan anahtarın üzerine yazılmaz. Yeniden kurulumda aynı anahtarlar kullanılır.

Dart tarafı bu anahtarlara [SecureKeyChannel](../lib/src/secure_key/secure_key_channel.dart) ile erişir. İmza 128, açık anahtar 130 karakterlik küçük harfli onaltılık metin olarak döner; Bluetooth'a yazmadan önce bayta çevirin.

## Kurulum sırası

```mermaid
sequenceDiagram
    participant T as Telefon
    participant S as Sunucu
    participant A as Araç
    T->>T: İki anahtarı üret veya var olanı kullan
    T->>S: Sertifika var mı? (certificateGet)
    alt Geçerli sertifika yok
        T->>T: Kısa sertifikayı hazırla ve imzala
        T->>S: Aracı sahiplik anahtarına bağla (ownerClaim)
        T->>S: Telefon anahtarını kaydet (phoneRelation)
        T->>S: Sertifika iste (certificateCreate)
        S-->>T: Bekleme süresi
        T->>S: Sertifikayı al (certificateGet)
    end
    T->>T: Sertifikayı şifreli sakla
    Note over A: Araç ekranında Erişim cihazı > Bağlan
    T->>A: Bluetooth eşleştirme (şasi numarasının son 6 hanesi)
    T->>A: El sıkışma
```

İlk Bluetooth eşleştirmesi sırasında aracın kendi ekranından da onay gerekir: **Araç > Güvenlik > Erişim cihazı** bölümünü açıp **Bağlan**'a dokunun, sonra telefondaki pencereye kodu girin. Bu adım atlanınca eşleştirme tamamlanmaz (gerçek araçta görüldü).

İlk sorguda geçerli sertifika bulunursa sunucudaki kayıt hiç değiştirilmez. Kendi uygulamanızda da bu denetimi atlamayın.

## Sunucu çağrıları

Yollar [API dosyasındaki](API-DOSYASI.md) `paths` bölümünden gelir. Açık anahtarlar onaltılık metin olarak gider.

| `paths` | İstek | Sorgu | Gövde |
|---|---|---|---|
| `certificateList` | GET | `phonePublicKey` | |
| `certificateGet` | GET | `vin`, `isOwner=true`, `phonePublicKey` | |
| `ownerClaim` | POST | `ownerPublicKey`, `vin`, `overwritePhoneRelation` | `{}` |
| `phoneRelation` | POST | `publicKey` | `publicKey`, `Platform`, `Language`, `PushNotificationToken`; dördü de tek elemanlı metin listesi |
| `certificateCreate` | POST | `phonePublicKey` | `vin`, `shortCertificateBase64`, `isOwnerCertificate: true` |

Yanıtlarda `resultEnum` ve `resultIndex` bulunur. HTTP 200 tek başına başarı demek değildir; `resultEnum` değerine bakın.

- **`ownerClaim`:** Önce `overwritePhoneRelation=false` ile çağırın. `RelationAlreadyExists` gelirse bağ zaten vardır, devam edin. `OverwriteDetection` gelirse başka bir telefonun kaydı ezilecek demektir; kullanıcının onayıyla bir kez `true` ile yineleyin.
- **`phoneRelation`:** `Success`, `Updated` ve `Created` başarıdır. Bu adım atlanırsa `certificateCreate`, `Failure` döndürür.
- **`certificateCreate`:** `timeToWaitBeforeFetch` kadar bekleyip `certificateGet` çağırın. Bu kod süreyi 10 saniyeyle sınırlar ve yarım saniye pay ekler.
- **`certificateGet`:** `certificateBase64` alanı Bluetooth'ta kullanılan 247 baytlık sertifikadır.

## Sertifikalar

**Kısa sertifika** telefonda hazırlanır ve 183 bayttır:

| Bayt | Uzunluk | Alan |
|---|---|---|
| 0 | 1 | `0x01` |
| 1–16 | 16 | Hesap kimliği (giriş belirtecindeki `sub`, UUID) |
| 17–33 | 17 | Şasi numarası, ASCII |
| 34–39 | 6 | Başlangıç zamanı |
| 40–45 | 6 | Bitiş zamanı (bir yıl sonrası) |
| 46–53 | 8 | Yetkiler: `01 01 01 01 01 00 00 00` |
| 54–118 | 65 | Sahiplik anahtarının açık kısmı |
| 119–182 | 64 | İlk 119 baytın sahiplik anahtarıyla imzası |

Zaman alanı UTC'dir: dakika, saat, gün, ay, yıl (2 bayt, küçük-endian). Yetki baytlarının tek tek anlamı bilinmiyor.

**Uygulama sertifikası** sunucudan gelir, 247 bayttır ve el sıkışmada olduğu gibi gönderilir. Son 64 baytının hangi anahtarla imzalandığı doğrulanmadı.

## Süre ve yenileme

Sertifika bir yıl geçerlidir. Uygulama onu kendiliğinden yeniler ([certificate_renewer.dart](../lib/src/digitalkey/certificate_renewer.dart)):

- Süresinin dörtte biri geçince arka planda yenisi istenir. İstek, kurulumun son adımıyla aynıdır: yeni anahtar üretilmez, `ownerClaim` çağrılmaz.
- Yenisi araçta bir kez çalışana kadar eskisi yedekte kalır. El sıkışma yenisiyle olmazsa eskisine dönülür ve bir ay sonra yeniden denenir.
- Olmayan yenileme ertesi gün yinelenir. Kullanıcı isterse anahtar ekranından hemen de yenileyebilir.

Yenilenen sertifika gerçek araçta henüz denenmedi. Aracın bitiş tarihini denetleyip denetlemediği de bilinmiyor.

## Saat anahtarı

Akıllı saatin kendi anahtar çifti vardır; telefonun anahtarı saate gönderilmez. Saat açık anahtarını telefona yollar, telefon onun için ayrı bir sertifika alır ([watch_certificate_service.dart](../lib/src/watch/watch_certificate_service.dart)):

1. `phoneRelation`, saatin açık anahtarıyla
2. Kısa sertifika: yukarıdaki düzenle aynıdır, ancak 54–118. baytlarda **saatin** açık anahtarı bulunur. İmzayı yine telefondaki sahiplik anahtarı atar
3. `certificateCreate`, saatin açık anahtarıyla. `isOwnerCertificate` yine `true` olmalıdır; gövdede ayrıca `vehicleName` ve `sessionId: null` bulunur
4. Bekleme süresinden sonra `certificateGet`
5. Gelen sertifikanın saatin anahtarını taşıdığını denetleyin; sunucu eski bir sertifikayı döndürebilir

`ownerClaim` çağrılmaz, telefonun sertifikası değişmez. Saat ile telefonun mesajları: [SAAT.md](SAAT.md).

## İnternetsiz kullanım

Araçla konuşmak için internet gerekmez. Gereken anahtar, sertifika ve aracın Bluetooth bilgisidir; üçü de telefonda durur (Bluetooth bilgisi, uygulamaya eklenen API dosyasındadır). Uygulama sertifikayı telefonda şifreli saklar, bağlanırken önce bu kopyayı kullanır ve internet varsa arkada tazeler. Sunucu sertifikanın artık olmadığını söylerse kopya silinir. Kod: [offline_vault.dart](../lib/src/offline/offline_vault.dart), [app_certificate_source.dart](../lib/src/digitalkey/app_certificate_source.dart).

Saat da aynı üç bilgiyi kendinde saklar ve telefon olmadan bağlanır: [SAAT.md](SAAT.md#kim-ne-yapar).

Giriş, ilk kurulum ve sertifika yenileme için internet gerekir.

## Sunucu reddederse

Sunucu oturumu, aracı veya cihazı kabul etmezse kod hatayı gösterir ve durur. Cihaz bütünlüğü denetimlerini aşmak bu projenin kapsamı dışındadır.
