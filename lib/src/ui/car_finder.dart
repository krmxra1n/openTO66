/// "Aracımı bul": aracın son konumunu telefonun harita uygulamasında açar.
///
/// Konum YALNIZCA kullanıcı dokununca okunur; ekranda gösterilmez, saklanmaz,
/// loglanmaz. Hata mesajları konum içermez.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cloud/cloud_providers.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

/// Harita uygulamasını açar (testlerde override edilir).
final mapLauncherProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Platformun harita bağlantısı.
Uri carMapUri(double lat, double lng, {required TargetPlatform platform}) =>
    platform == TargetPlatform.iOS
    ? Uri.https('maps.apple.com', '/', {'ll': '$lat,$lng', 'q': 'Aracım'})
    : Uri.parse('geo:$lat,$lng?q=$lat,$lng(${Uri.encodeComponent('Aracım')})');

/// Başarılıysa `null`, değilse kullanıcıya gösterilecek mesaj döner.
final findCarProvider = Provider<Future<String?> Function()>((ref) {
  return () async {
    final entry = ref.read(selectedVehicleProvider);
    if (entry == null) return 'Önce bir araç seçin.';
    try {
      final p = await ref
          .read(vehicleServiceProvider)
          .fetchLocationPoint(entry);
      if (p == null) return 'Aracın konumu şu anda alınamıyor.';
      final ok = await ref.read(mapLauncherProvider)(
        carMapUri(p.latitude, p.longitude, platform: defaultTargetPlatform),
      );
      return ok ? null : 'Harita uygulaması açılamadı.';
    } on Exception catch (e) {
      final text = friendlyError(e);
      return text.startsWith('Beklenmeyen')
          ? 'Harita uygulaması açılamadı.'
          : text;
    }
  };
});
