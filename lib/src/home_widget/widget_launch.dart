/// Widget'a dokununca uygulamanın açılacağı ekranı alır.
///
/// Hedefler [NotifyTarget] içindedir (Aracım, Şarj, Klima, Anahtar, Rota);
/// yönlendirme bildirimlerle aynı `NotificationNavigator` üzerinden yapılır (oturum/araç hazır değilse hedef
/// bekletilir). Payload yalnızca sabit bir rota anahtarıdır; VIN/konum taşımaz.
///
///  * Android: `PendingIntent` kendi eylem + `target` extra'sını taşır
///    (veri URI'si YOK; Flutter'ın otomatik derin bağlantı işleyişi devreye
///    girmez). `MainActivity` değeri `dev.opento66/widget_launch`
///    kanalıyla iletir.
///  * iOS: `widgetURL(opento66://open?homeWidget&target=charging)`; `home_widget`
///    eklentisi URL'yi yakalar (`homeWidget` sorgusu olan URL'leri Flutter'ın
///    yönlendiricisine iletmez).
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

import '../notifications/notification_content.dart' show NotifyTarget;

const MethodChannel kWidgetLaunchChannel = MethodChannel(
  'dev.opento66/widget_launch',
);

/// "charging", "vehicle", "climate", "key", "route" → hedef; bilinmeyen → null.
NotifyTarget? parseWidgetTarget(String? raw) => switch (raw) {
  'charging' => NotifyTarget.charging,
  'vehicle' => NotifyTarget.vehicle,
  'climate' => NotifyTarget.climate,
  'key' => NotifyTarget.key,
  'route' => NotifyTarget.route,
  _ => null,
};

/// iOS widget URL'si: `opento66://open?homeWidget&target=charging`.
NotifyTarget? parseWidgetUri(Uri? uri) =>
    uri == null ? null : parseWidgetTarget(uri.queryParameters['target']);

class WidgetLaunchBridge {
  WidgetLaunchBridge({MethodChannel? channel})
    : _channel = channel ?? kWidgetLaunchChannel;

  final MethodChannel _channel;
  StreamSubscription<Uri?>? _iosSub;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Soğuk açılışta (varsa) bekleyen hedefi alır ve temizler.
  Future<NotifyTarget?> consumeInitial() async {
    try {
      if (_isAndroid) {
        return parseWidgetTarget(
          await _channel.invokeMethod<String>('consume'),
        );
      }
      if (_isIos) {
        return parseWidgetUri(
          await HomeWidget.initiallyLaunchedFromHomeWidget(),
        );
      }
    } on Object {
      // Eklenti/platform yoksa (test, masaüstü) sessizce devam.
    }
    return null;
  }

  /// Uygulama açıkken gelen dokunmaları dinler.
  void listen(void Function(NotifyTarget target) onTarget) {
    if (_isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'open') {
          final t = parseWidgetTarget(call.arguments as String?);
          if (t != null) onTarget(t);
        }
        return null;
      });
    } else if (_isIos) {
      try {
        _iosSub = HomeWidget.widgetClicked.listen((uri) {
          final t = parseWidgetUri(uri);
          if (t != null) onTarget(t);
        }, onError: (Object _) {});
      } on Object {
        // Eklenti yoksa dinleme yok.
      }
    }
  }

  void dispose() {
    if (_isAndroid) _channel.setMethodCallHandler(null);
    _iosSub?.cancel();
    _iosSub = null;
  }
}
