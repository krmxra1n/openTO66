# Bulut servisleri

Uygulamanın sunucudan ne istediğini ve yanıtın hangi alanlarını okuduğunu anlatır. Adresler ve yollar bu repoda yoktur; aşağıdaki `paths` ve `hosts` adları [API dosyasındaki](API-DOSYASI.md) alanlardır. Kod: [lib/src/auth/](../lib/src/auth/) ve [lib/src/cloud/](../lib/src/cloud/).

Servisler resmi olarak belgelenmemiştir ve haber verilmeden değişebilir. Alanların hepsinin gelmeyebileceğini varsayın; bu kod eksik alanı "veri yok" sayar.

## Giriş

Standart OAuth 2.0 yetkilendirme kodu akışıdır. İstemci sırrı yoktur, PKCE (S256) kullanılır.

1. Rastgele `code_verifier`, `state` ve `nonce` üretin.
2. `authorizeEndpoint` adresini **sistem tarayıcısında** açın. (Bu uygulama yalnızca iOS 15.4 öncesinde kendi penceresini kullanır; nedeni [IOS.md](IOS.md#bilinmesi-gerekenler) içindedir.) Parametreler: `client_id`, `redirect_uri`, `response_type=code`, `scope`, `state`, `nonce`, `code_challenge`, `code_challenge_method=S256`.
3. Dönüşte `state` değerini karşılaştırın.
4. `tokenEndpoint` adresine form gövdesiyle POST gönderin: `grant_type=authorization_code`, `client_id`, `code`, `redirect_uri`, `code_verifier`.
5. Süre dolmadan yenileyin: `grant_type=refresh_token`, `client_id`, `refresh_token`.

Dikkat edilecekler:

- Aynı anda birden fazla yenileme isteği göndermeyin. Uygulama, ön plan ve arka plan için ortak bir kilit kullanır.
- Oturumu yalnızca sunucu `invalid_grant` derse kapatın. Ağ hatasında kapatmayın; dijital anahtar internetsiz de çalışmalıdır.
- Hesap kimliği, erişim belirtecindeki `sub` alanıdır.

## Ortak kurallar

Her REST isteğinde `Authorization: Bearer …`, `Accept: application/json`, `Accept-Language: tr` ve API dosyasındaki `headers` gönderilir.

| Yanıt | Anlamı |
|---|---|
| 401 | Oturum geçersiz |
| 403 | İzin yok. Bu kod REST'te 403'ü de oturum reddi sayar, klimada ayrı gösterir |
| 204 veya boş gövde | Kayıt yok |

## Araçlar ve durum

| `paths` | Sunucu | İstek | Ne verir |
|---|---|---|---|
| `vehicleList` | araç | GET | `ownedVins`, `friendVins` |
| `vehicleInfo` | araç | GET, `vin` | Telemetri |
| `configuration` | araç | GET, `vin` | Birim tercihleri |
| `navVehicles` | navigasyon | GET | Ad, model, batarya kapasitesi |
| `otaUpdate` | araç | GET | Bekleyen yazılım güncellemeleri |

Araç kaydındaki alanlar: `vinNumber`, `plateNumber`, `name`, `manufacture`, `model`, `year`. Navigasyon kaydı plakayla eşleştirilir.

`vehicleInfo` yanıtında, `telemetry` altında okunan alanlar:

| Bilgi | Yol | Birim |
|---|---|---|
| Batarya | `battery.content.batteryStateOfCharge.batteryStateOfChargeValue` | % |
| Batarya enerjisi | `battery.content.batteryTotalEnergy.batteryTotalEnergyValue` | kWh |
| Batarya sıcaklığı | `battery.content.temperature` | °C |
| 12 V batarya | `batteryPowerStatus.batteryPowerStatusContent.lowVoltageStateOfChargeValue.lowVoltageStateOfChargeValue` | % |
| Menzil | `vehicleRange.content.estRange.range` | km |
| Toplam mesafe | `odometerStatus.odometerStatusContent.odometer.odometerValue` | **metre** |
| Dış sıcaklık | `odometerStatus.odometerStatusContent.outsideTemp.outsideTempValue` | °C |
| İç sıcaklık | `odometerStatus.odometerStatusContent.insideTemp.insideTempValue` | °C |
| Lastik basıncı | `tirePressure.content.frontLeft.frontLeftValue` (diğer köşeler aynı düzende) | kPa |
| Lastik sıcaklığı | `tireTemperature.tireTemperatureContent.frontLeftTireTemp.frontLeftTireTempValue` | °C |
| Konum | `location.content.latitude.latitudeValue`, `location.content.longitude.longitudeValue` | derece |
| Sürüş modu | `driveMode.content.driveModeState.driveMode` | `DRIVEMODE_…` |
| Şarj durumu | `obcState.content.chargeMode.chargeModeEnumValue` | `CHRGMODE_…` |
| Araç durumu | `vehicleStatus.content.vehicleStat.vehicleStatusValueEnum` | `VehStat_…` |
| Son veri zamanı | `updatedOn` | tarih |

Sabit değerlerin Türkçe karşılıkları [unit_convert.dart](../lib/src/cloud/unit_convert.dart) içindedir.

**Veri eski olabilir.** Araç derin uykuya geçince veri göndermeyi bırakır; sunucu son bilinen değeri döndürür. Ekranda her zaman `updatedOn` zamanını gösterin.

### Şarj

Sunucu şarj gücünü, kalan süreyi, şarj türünü ve hedefi vermez. Uygulama bunları art arda gelen batarya enerjisi ve yüzdesinden tahmin eder: [charge_estimator.dart](../lib/src/charging/charge_estimator.dart).

## Klima

REST değil, gRPC'dir (HTTP/2). Sunucu `hosts.climate` ve `hosts.climatePort`, yollar `climateStatus` ve `climateCommand` alanlarındadır.

```proto
syntax = "proto3";

message GetClimateControlRequest { string vin = 1; }
message ClimateControlCommandRequest { string vin = 1; HvacInfo hvac = 2; }
message ClimateControlStatusResponse { HvacInfo hvac = 1; }
message HvacInfo { bool activate = 1; Temperature mainTemperature = 2; }
message Temperature { float value = 1; }
```

- Durum çağrısı akış döndürür; ilk mesaj yeterlidir.
- Uygulama 16–30 °C dışında bir sıcaklık göndermez.
- Belirteç `authorization` başlığında gider. gRPC 16 oturum, 7 izin hatasıdır.
- Komutun kabul edilmesi klimanın çalıştığını göstermez; sonucu durum çağrısıyla doğrulayın.
- Akıllı saat bu servise bağlanmaz. Saatten gelen klima isteğini telefon bir kez gönderir ve sonucu saate bildirir: [SAAT.md](SAAT.md#mesajlar).

`TESTVIN0000000001` için 22 °C'de açma komutu, 5 baytlık gRPC çerçevesiyle:

```text
00 00 00 00 1e
0a 11 54 45 53 54 56 49 4e 30 30 30 30 30 30 30 30 30 31
12 09 08 01 12 05 0d 00 00 b0 41
```

### Aracı uyandırma

Derin uykudaki araçtan veri istemek için bilinen bir çağrı yoktur. Kapalı klimaya "kapat" komutu göndermek araçta denendi ve işe yaramadı.

## Sürüş günlüğü

Yalnızca okunur, araç sunucusundadır.

| Ne | Yol | Sorgu |
|---|---|---|
| Haftalık | `driveBase`/{şasi no}/`driveWeekly` | `anchor_date=YYYY-MM-DD`, `limit`, `offset` |
| Aylık | `driveBase`/{şasi no}/`driveMonthly` | `anchor_month=YYYY-MM`, `limit`, `offset` |
| Yıllık | `driveBase`/{şasi no}/`driveAnnual` | `anchor_year=YYYY`, `limit`, `offset` |
| Tek yolculuk | `driveBase`/{şasi no}/`driveJourneys`/{yolculuk kimliği} | |

- `limit` için 200 çalışır, 500 reddedilir.
- `journeys_pagination.has_more` doğru olduğu sürece `offset` değerini artırarak devam edin.
- Dönem yanıtı: `summary` (toplam km, süre, hız, puan), `period_km` (grafik) ve `journeys`.
- Yolculuk kaydı: `journey_id`, `start_ts`, `end_ts`, `total_distance_km`, `total_kwh_consumed`, `duration_min`, `avg_speed_kmh`, `avg_kwh_per_100km`, `end_soc_pct`, `journey_score`, `start_location`, `end_location`.
- Yolculuk kimliği şasi numarası içerebilir; ekranda ve kayıtlarda göstermeyin.

Bütün alanlar: [drive_models.dart](../lib/src/cloud/drive_models.dart). `navJourneys` ise navigasyon sunucusundaki eski rota kayıtlarıdır ve bütün sürüşleri içermez.

### Sürüş içgörüleri

`driveBase`/{şasi no}/`driveInsights`, araç sunucusu, GET. Okunan alanlar:

- `this_month`, `last_month` (veya `last_month_calendar`), `all_time`: dönem özetleri (mesafe, süre, tüketim, puan)
- `comparison`: geçen aya göre `higher`, `lower` veya `equal`
- `community_comparison`: `you` ve `community` ortalamaları
- `last_charge`: enerji, `total_price`, `currency`, `charge_type`
- `last_journey`: mesafe, süre, il ve ilçe

Koordinatlar ve kayıt kimlikleri modele alınmaz. Kod: [drive_insights.dart](../lib/src/cloud/drive_insights.dart)

## Servis durumu

`serviceCards`/{şasi no}, araç sunucusu, GET. `datas` listesindeki her iş emrinde okunan alanlar: `processType`, `currentStatus` ve `status`, `lastUpdatedDate`, `offeredRequests` (açıklama ve `isCompleted`), `offeredRequestProgress` (`completedOfferedReqCount`, `totalOfferedReqCount`). Kod: [service_cards.dart](../lib/src/cloud/service_cards.dart)

## Destek kayıtları

`supportTickets`, destek sunucusu (`hosts.support`), GET. Hesaba bağlıdır, araç seçimi gerekmez. Okunan alanlar: `ticketStatus`, `ticketType`, `category`, `subCategory`, `priorityLevel`, `description`, `createDate`, `endDate`. Kayıt kimlikleri gösterilmez. Kod: [support_tickets.dart](../lib/src/cloud/support_tickets.dart)

## Araca rota gönderme

`route` yolu, navigasyon sunucusu. GET kayıtlı rotayı verir, POST yenisini kaydeder.

```json
{
  "source": "API dosyasındaki route.source",
  "startingPoint": { "placeName": "…", "geolocation": { "latitude": 0, "longitude": 0 } },
  "arrivalPoint": { "placeName": "…", "geolocation": { "latitude": 0, "longitude": 0 }, "address": { "city": "…" } },
  "waypoints": []
}
```

`address` alanları: `countryCode`, `countryName`, `county`, `city`, `district`, `subDistrict`, `street`, `block`, `postalCode`, `houseNumber`. Bilinmeyen alanlar, hiçbiri bilinmiyorsa `address` da yazılmaz. Bu kod başlangıç ve varış noktasını zorunlu tutar; başlangıç aracın son konumudur.

Gönderdikten sonra GET ile kaydı okuyup hedefin değiştiğini doğrulayın. Gövde biçimi incelemeden çıkarıldı; sunucunun hangi alanları zorunlu tuttuğu bilinmiyor.

### Harita bağlantısından konum

Google Haritalar'ın telefondan paylaştığı bağlantılar **koordinat içermez**; yalnızca yer adı ve `ftid` yer kimliği bulunur. İzlenen yol:

1. Paylaşılan metindeki ilk harita bağlantısı alınır, kısa bağlantı yönlendirme izlenerek açılır.
2. Bağlantıda koordinat varsa kullanılır.
3. Yoksa yer adı telefonun adres bulucusunda aranır (Android `Geocoder`, iOS `CLGeocoder`). API anahtarı gerekmez.
4. Yer kimliğinin ilk yarısı bir S2 hücresidir ve yaklaşık konumu verir. Ölçülen sapma 2,5 km'ye kadar çıktığı için hedef olarak kullanılmaz; sonuçların en yakınını seçmeye ve 15 km'den uzak olanı reddetmeye yarar.
5. Yer kimliği yoksa bulunan yer kesin sayılmaz ve kullanıcı onaylamadan gönderilmez.

Kod: [route_service.dart](../lib/src/cloud/route_service.dart), [place_hint.dart](../lib/src/cloud/place_hint.dart), [route_send.dart](../lib/src/ui/route_send.dart). iOS'ta paylaş menüsü yoktur; bunun için ayrı bir paylaşma uzantısı gerekir.

## Dijital anahtar çağrıları

[DIJITAL-ANAHTAR.md](DIJITAL-ANAHTAR.md#sunucu-çağrıları)
