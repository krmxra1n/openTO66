# Widget'lar ve saat kadranı

iPhone ([ios/OpenTo66Widget/](../ios/OpenTo66Widget/)), Android ([android/app/src/main/](../android/app/src/main/)) ve Apple Watch kadranı ([ios/OpenTo66Watch/Widget/](../ios/OpenTo66Watch/Widget/)) aynı kurallara uyar. Bu sözleşme değişirse hepsi ve [lib/src/home_widget/](../lib/src/home_widget/) birlikte değişir.

## Kurallar

- Widget yalnızca gösterir ve uygulamayı doğru sayfada açar. **Araca komut göndermez.**
- Şasi numarası, plaka, konum, oturum, kullanıcı ve araç adı widget'a yazılmaz.
- Veri 2 saatten eskiyse soluk çizilir ve "Son veri 11:46" yazar. Eski veride "şarjda" denmez.
- Hiç veri yoksa "Uygulamayı aç" yazar.
- Bilinmeyen değer "—" olur; tahmin uydurulmaz.

## Telefon widget'ları

| Ad | iPhone `kind` | iPhone boyları | Android sınıfı | Android boyu | Dokununca |
|---|---|---|---|---|---|
| Araç | `OpenTo66Widget` | küçük, orta, büyük; iOS 16+ kilit ekranı | `OpenTo66SmallWidgetProvider`, `OpenTo66MediumWidgetProvider` | 2×2, 4×2 | `vehicle` (şarjdaysa `charging`) |
| Batarya halkası | `OpenTo66Battery` | küçük | `OpenTo66BatteryWidgetProvider` | 2×2 | `vehicle` (şarjdaysa `charging`) |
| Şarj | `OpenTo66Charge` | küçük, orta | `OpenTo66ChargeWidgetProvider` | 4×2 | `charging` |
| Klima | `OpenTo66Climate` | küçük | `OpenTo66ClimateWidgetProvider` | 2×2 | `climate` |
| Lastikler | `OpenTo66Tires` | küçük, orta | `OpenTo66TiresWidgetProvider` | 2×2 | `vehicle` |
| Kısayollar | `OpenTo66Shortcuts` | küçük (yalnız Anahtar), orta (dört düğme) | `OpenTo66ShortcutsWidgetProvider` | 4×1 | düğmenin hedefi |

Kısayol düğmeleri soldan sağa: **Anahtar** (`key`), **Klima** (`climate`), **Şarj** (`charging`), **Rota** (`route`). Anahtar düğmesi uygulamayı açıp araca bağlanmayı başlatır; komut göndermez.

### Dokunma hedefleri

- iPhone: `opento66://open?homeWidget&target=<hedef>`. `homeWidget` sorgusu, `home_widget` eklentisinin adresi yakalaması için gereklidir.
- Android: `OpenTo66WidgetRenderer.ACTION_OPEN` ve `EXTRA_TARGET=<hedef>`. Her hedefin `PendingIntent` istek kodu ayrıdır; yoksa Android ilk hedefi hepsine verir.

### Veri alanları

Kaynak: [widget_snapshot.dart](../lib/src/home_widget/widget_snapshot.dart) (`WidgetKeys`). iPhone'da ortak alan (App Group) `UserDefaults`, Android'de `home_widget` tercihleri.

| Anahtar | Tür | Örnek | Anlam |
|---|---|---|---|
| `tw_schema` | Int | `1` | sürüm |
| `tw_model`, `tw_color`, `tw_car_id` | String | `SUV` | görsel seçimi |
| `tw_car` | String | dosya yolu | araç çizimi; iPhone'da `<ortak alan>/home_widget/tw_car.png` |
| `tw_soc` | Int | `72` | batarya % |
| `tw_range` | Int | `294` | menzil, km |
| `tw_energy` | String | `64 kWh` | bataryadaki enerji |
| `tw_charging` | Bool | `true` | şarjda |
| `tw_power` | String | `8,3 kW` | şarj gücü (yalnız şarjda) |
| `tw_eta` | String | `~15:05` | tahmini bitiş (yalnız şarjda) |
| `tw_remain` | String | `%100'e 3 sa 10 dk` | kalan süre (yalnız şarjda) |
| `tw_inside`, `tw_outside` | Int | `21` | iç ve dış sıcaklık, °C |
| `tw_tire_fl`, `tw_tire_fr`, `tw_tire_rl`, `tw_tire_rr` | String | `2,6` | sol ön, sağ ön, sol arka, sağ arka basınç |
| `tw_tire_unit` | String | `bar` | basınç birimi |
| `tw_updated_ms` | Int (ms) | | verinin zamanı |
| `tw_updated_text` | String | `11:46` | hazır yazı |

Eksik anahtar "bilinmiyor" demektir.

### iPhone'da ortak alan adı

Ad sabit değildir: uygulamayı imzalayan araç kendi adını verebilir (ör. `group.<uygulama kimliği>.<takım>`). Ad, çalışırken imza profilinden okunur:

- Swift: `SharedGroup.identifier` ([SharedGroup.swift](../ios/OpenTo66Watch/Core/Sources/OpenTo66WatchCore/Support/SharedGroup.swift); iPhone widget'ı da aynı dosyayı derler)
- Dart: `resolveAppGroupId()` ([app_group.dart](../lib/src/home_widget/app_group.dart))

İkisinde de kural aynıdır: `group.dev.opento66.shared` verildiyse o, yoksa verilen ilk ad, profil yoksa sabit ad.

## Saat kadranı

| Ad | Apple Watch `kind` | Wear OS servisi | Dokununca |
|---|---|---|---|
| Batarya | `OpenTo66FaceBattery` | `BatteryComplicationService` | uygulama açılır |
| Araç anahtarı | `OpenTo66FaceKey` | `KeyComplicationService` | doğrudan anahtar düğmeleri açılır |

Veri `FaceSnapshot` ile saat uygulamasından gelir. Apple Watch'ta ortak alan verilmediyse kadran yine çalışır, yalnızca yüzde yerine araç simgesi görünür.
