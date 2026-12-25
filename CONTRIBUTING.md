# Katkıda bulunma

openTO66'ya zaman ayırdığınız için teşekkürler. Katkı yalnızca kod demek değildir: aracınızda denediğiniz bir özelliğin sonucunu yazmak da projeyi ilerletir.

*Issues and pull requests in English are welcome.*

## Nereden başlamalı

| Yapmak istediğiniz | Yol |
|---|---|
| Soru sormak, fikir danışmak | [Discussions](https://github.com/krmxra1n/openTO66/discussions) |
| Hata bildirmek, özellik önermek | [Yeni konu](https://github.com/krmxra1n/openTO66/issues/new/choose) |
| Araçta denediğiniz bir şeyi bildirmek | [Araç denemesi](https://github.com/krmxra1n/openTO66/issues/new?template=arac-denemesi.yml) |
| Güvenlik açığı bildirmek | [SECURITY.md](SECURITY.md). Herkese açık konu açmayın |
| Kod veya belge yazmak | Aşağıdaki adımlar ve [Geliştirici rehberi](docs/GELISTIRICI.md) |

[Durum tablosunda](README.md#durum) "araçta doğrulanmadı" yazan her satır için deneme sonucuna ihtiyaç var.

## Paylaşılmaması gerekenler

Konularda, tartışmalarda, ekran görüntülerinde ve kodda şunlar bulunmamalıdır:

- **API dosyası** ve içindeki adresler, yollar veya kimlikler. Bu dosyayı istemek için de konu açmayın.
- **Kişisel bilgiler:** şasi numarası, plaka, konum, e-posta, telefon, oturum bilgisi, sertifika, Bluetooth kaydı. Testlerde yalnızca uydurma veri kullanın.
- **Araç üreticisine ait içerik:** ad, logo, araç görseli veya resmi uygulamadan alınmış kod.
- **Derlenmiş paketler:** APK, AAB, IPA. Bu depo hazır derleme paylaşmaz.

Bunlardan birini yanlışlıkla paylaştıysanız metni düzeltmek yetmez, eski hâli düzenleme geçmişinde kalır. Geçmişten de silin; oturum bilgisi paylaştıysanız hesabınızın parolasını değiştirin.

## Geliştirme ortamı

Uygulamayı derlemek için [README](README.md#derleme) yeterlidir. Testler için araç, hesap veya API dosyası gerekmez:

```bash
flutter pub get
dart format lib test tool test_driver
flutter analyze
flutter test -x screenshot
```

Saat uygulamalarına dokunduysanız ilgili olanı da çalıştırın:

```bash
swift test --package-path ios/OpenTo66Watch/Core   # Mac veya Linux
cd wear && ./gradlew :core:test
```

## Değişiklik göndermek

1. Büyük bir değişiklikten önce konu açın. Böylece kabul edilmeyecek bir işe zaman harcamazsınız.
2. Depoyu forklayın ve `main` dalından yeni bir dal açın.
3. Tek bir konuya odaklanın. Küçük değişiklikler daha hızlı incelenir.
4. Davranışı değiştirdiyseniz test ekleyin, anlattığı şey değişen belgeyi de güncelleyin.
5. Ekran değiştiyse ekran görüntüsü ekleyin.
6. Pull request açın ve şablonu doldurun. İlk katkınızda otomatik testler, onay verildikten sonra başlar.

Onaylanan değişiklik `main` dalına tek commit olarak eklenir.

## Kod kuralları

- [Uyulması gereken kurallar](docs/GELISTIRICI.md#uyulması-gereken-kurallar) her katkı için geçerlidir. En önemlisi: araç komutu yalnızca kullanıcının dokunuşuyla gider.
- Yeni bir araç komutu, giriş veya imza değişikliği için önce konu açın. Bunlar başkasının aracını etkileyebilir.
- "Denendi" yazıyorsanız neyle denediğinizi de yazın: gerçek araç, emülatör veya yalnızca test.
- Yorumlar ve arayüz metinleri Türkçedir.

## Lisans

Gönderdiğiniz katkı projenin [MIT lisansı](LICENSE) altında yayımlanır. Yalnızca kendi yazdığınız veya bu lisansla paylaşma hakkınız olan içeriği gönderin.
