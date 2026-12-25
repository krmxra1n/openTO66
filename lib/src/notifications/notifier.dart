/// flutter_local_notifications sarmalayıcısı: kanallar, izin akışı, gösterim.
///
/// İzin YALNIZCA ayarlar ekranındaki açıklama kartı butonuyla istenir
/// ([Notifier.requestPermission]); `initialize` hiçbir izin istemez.
///
/// GÜVENLİK: Bildirim içeriğine/payload'a hassas veri girmez
/// ([NotificationContent] yalnızca sayı ve sabit anahtar taşır).
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notification_content.dart';

enum NotifyPermission { granted, denied }

/// Test için soyut arayüz.
abstract class AppNotifier {
  /// Eklentiyi başlatır (izin İSTEMEZ). [onTap] bildirime dokunulunca
  /// güvenli payload ile çağrılır.
  Future<void> initialize({void Function(String? payload)? onTap});

  Future<NotifyPermission> permission();

  /// Sistem izin diyaloğunu açar (yalnızca kullanıcı butonundan çağrılmalı).
  Future<bool> requestPermission();

  Future<void> show(NotificationContent content);

  /// Android: kalıcı, sessiz canlı şarj bildirimi (ilerleme çubuklu).
  Future<void> showLive({
    required String title,
    required String body,
    required int progress,
  });

  Future<void> cancel(int id);

  /// Uygulama bir bildirimle açıldıysa payload'ı (yoksa null).
  Future<String?> launchPayload();

  Future<void> openSystemSettings();
}

/// Android küçük ikon (beyaz vektör şimşek): res/drawable/ic_stat_bolt.xml
const String kStatIcon = 'ic_stat_bolt';

bool get _isAndroid => !kIsWeb && Platform.isAndroid;
bool get _isIos => !kIsWeb && Platform.isIOS;

class LocalNotifier implements AppNotifier {
  LocalNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> initialize({void Function(String? payload)? onTap}) async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(kStatIcon),
        // Başlatma sırasında izin İSTENMEZ (izinsiz ilk açılış kuralı).
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (r) => onTap?.call(r.payload),
    );
    if (_isAndroid) {
      for (final c in const [NotifyChannel.charge, NotifyChannel.alerts]) {
        await _android?.createNotificationChannel(
          AndroidNotificationChannel(
            c.id,
            c.title,
            description: c.description,
            importance: c == NotifyChannel.alerts
                ? Importance.high
                : Importance.defaultImportance,
          ),
        );
      }
    }
    _ready = true;
  }

  @override
  Future<NotifyPermission> permission() async {
    if (_isAndroid) {
      final on = await _android?.areNotificationsEnabled();
      return on == true ? NotifyPermission.granted : NotifyPermission.denied;
    }
    if (_isIos) {
      final o = await _ios?.checkPermissions();
      return (o?.isEnabled ?? false)
          ? NotifyPermission.granted
          : NotifyPermission.denied;
    }
    return NotifyPermission.denied;
  }

  @override
  Future<bool> requestPermission() async {
    if (_isAndroid) {
      return (await _android?.requestNotificationsPermission()) ?? false;
    }
    if (_isIos) {
      return (await _ios?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          )) ??
          false;
    }
    return false;
  }

  @override
  Future<void> show(NotificationContent c) async {
    final android = AndroidNotificationDetails(
      c.channel.id,
      c.channel.title,
      channelDescription: c.channel.description,
      icon: kStatIcon,
      importance: c.channel == NotifyChannel.alerts
          ? Importance.high
          : Importance.defaultImportance,
      priority: c.channel == NotifyChannel.alerts
          ? Priority.high
          : Priority.defaultPriority,
      silent: c.silent,
      playSound: !c.silent,
      enableVibration: !c.silent,
    );
    final ios = DarwinNotificationDetails(
      presentSound: !c.silent,
      interruptionLevel: c.silent
          ? InterruptionLevel.passive
          : InterruptionLevel.active,
    );
    await _plugin.show(
      id: c.id,
      title: c.title,
      body: c.body,
      notificationDetails: NotificationDetails(android: android, iOS: ios),
      payload: c.payload,
    );
  }

  @override
  Future<void> showLive({
    required String title,
    required String body,
    required int progress,
  }) async {
    if (!_isAndroid) return;
    final android = AndroidNotificationDetails(
      NotifyChannel.live.id,
      NotifyChannel.live.title,
      channelDescription: NotifyChannel.live.description,
      icon: kStatIcon,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      onlyAlertOnce: true,
      silent: true,
      playSound: false,
      enableVibration: false,
      showWhen: false,
      showProgress: true,
      maxProgress: 100,
      progress: progress.clamp(0, 100),
    );
    await _plugin.show(
      id: kLiveNotificationId,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(android: android),
      payload: NotifyTarget.charging.payload,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<String?> launchPayload() async {
    final d = await _plugin.getNotificationAppLaunchDetails();
    if (d?.didNotificationLaunchApp ?? false) {
      return d?.notificationResponse?.payload;
    }
    return null;
  }

  @override
  Future<void> openSystemSettings() async {
    if (_isAndroid) {
      await _android?.openAppNotificationSettings();
    } else if (_isIos) {
      await _ios?.openAppNotificationSettings();
    }
  }
}
