# API dosyası

Uygulamanın kaynak kodunda sunucu adresi, servis yolu veya istemci kimliği yoktur. Bu bilgiler, kullanıcının **Ayarlar > API** sayfasından (veya giriş ekranındaki **API dosyası ekle** düğmesinden) seçtiği bir JSON dosyasından okunur. Dosya eklenmeden giriş yapılamaz.

Bu repo gerçek bir API dosyası içermez. Uydurma değerlerle hazırlanmış örnek: [api-ornek.json](api-ornek.json). Testler de bu örnekle çalışır.

## Alanlar

| Bölüm | İçerik |
|---|---|
| `format`, `version` | Her zaman `opento66-api` ve `1` |
| `name` | API sayfasında görünen ad |
| `auth` | Giriş ve oturum adresleri, istemci kimliği, dönüş adresi, kapsam (OAuth 2.0, PKCE) |
| `hosts` | Araç, navigasyon, klima ve destek (`support`) sunucuları |
| `bluetooth` | Aracın Bluetooth adının başı (`namePrefix`) ile `service`, `command` ve `status` UUID'leri |
| `headers` | Her isteğe eklenecek başlıklar; yalnızca `x-` ile başlayanlar. İsteğe bağlı |
| `paths` | Servis yolları. `driveWeekly`, `driveMonthly`, `driveAnnual` ve `driveJourneys`, `driveBase` altındaki tek yol parçalarıdır |
| `models` | Sunucunun SUV ve sedan için gönderdiği model kodları |
| `route` | Rota gönderirken beklenen kaynak değeri ve yanıttaki hesap kimliği alanı |

Eksik veya hatalı alan, dosya seçilince adıyla bildirilir. Şu alanlar isteğe bağlıdır:

- `headers`
- `bluetooth` (yoksa telefonun ve saatin dijital anahtarı çalışmaz)
- `paths.driveInsights`, `paths.serviceCards`
- `paths.supportTickets` ve `hosts.support` (ilki varsa ikincisi de gerekir)

İsteğe bağlı bir yol yoksa dosya yine çalışır; yalnızca o ekran, güncel dosyanın eklenmesi gerektiğini söyler.

Saat uygulamaları bu dosyayı okumaz. Telefon, `bluetooth` bölümünü oturumla birlikte eşli saate gönderir; sunucu adresleri saate gitmez.

Android'de girişten uygulamaya dönüş şeması derleme sırasında sabittir. `callbackScheme` değeri `superapp` değilse `android/app/src/main/AndroidManifest.xml` içindeki `android:scheme` değerini de değiştirip uygulamayı yeniden derleyin.

## Güvenlik

API dosyası, giriş sayfasını ve oturum bilgisinin gönderileceği sunucuları belirler. Kötü niyetli bir dosya hesabınızı ele geçirmek için kullanılabilir.

- Yalnızca güvendiğiniz birinden aldığınız dosyayı ekleyin ve onay ekranındaki adresleri kontrol edin.
- Uygulama yalnızca `https` adreslerini kabul eder.
- Dosya değiştirilir veya kaldırılırsa açık oturum önce kapatılır; eski oturum bilgisi yeni sunucuya gönderilmez.
- Dosyaya parola, oturum anahtarı veya kişisel bilgi yazmayın.
