// Bildirim testleri için sahte bildirici ve zamanlayıcı.

import 'package:opento66/src/background/scheduler.dart';
import 'package:opento66/src/notifications/notification_content.dart';
import 'package:opento66/src/notifications/notifier.dart';

class FakeNotifier implements AppNotifier {
  final List<NotificationContent> shown = [];
  int permissionRequests = 0;
  NotifyPermission perm = NotifyPermission.granted;
  bool grantOnRequest = true;
  int settingsOpened = 0;

  @override
  Future<void> initialize({void Function(String? payload)? onTap}) async {}

  @override
  Future<NotifyPermission> permission() async => perm;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    if (grantOnRequest) perm = NotifyPermission.granted;
    return grantOnRequest;
  }

  @override
  Future<void> show(NotificationContent content) async => shown.add(content);

  @override
  Future<void> showLive({
    required String title,
    required String body,
    required int progress,
  }) async {}

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<String?> launchPayload() async => null;

  @override
  Future<void> openSystemSettings() async => settingsOpened++;
}

class FakeScheduler implements MonitorScheduler {
  int enabled = 0;
  int disabled = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> enable() async => enabled++;

  @override
  Future<void> disable() async => disabled++;
}
