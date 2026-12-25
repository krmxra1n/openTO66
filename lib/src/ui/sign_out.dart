/// Oturumu kapatma sırası (Ayarlar ve API sayfası ortak kullanır).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../ble/smart_access_providers.dart';
import '../home_widget/widget_providers.dart';
import '../notifications/notification_providers.dart';
import 'ui_providers.dart';

/// [container] ile çalışır: çıkışta ekran kapanabileceği için `WidgetRef`
/// yarıda geçersiz kalabilir. Temizlik adımlarının hatası veya takılması çıkışı engellemez;
/// yalnızca oturumun silinememesi hata olarak döner.
Future<void> signOut(ProviderContainer container) async {
  Future<void> attempt(Future<void>? Function() step) async {
    try {
      await step()?.timeout(const Duration(seconds: 5));
    } catch (_) {
      // En iyi çaba; çıkış sürer.
    }
  }

  // Önce araç bağlantısını bırak.
  if (container.exists(smartAccessControllerProvider)) {
    await attempt(
      () => container.read(smartAccessControllerProvider).disconnect(),
    );
  }
  // Bildirim izleme durumunu sıfırla (yeni hesap temel durumdan başlar).
  await attempt(() => container.read(foregroundMonitorProvider)?.onLogout());
  // Ana ekran widget'larındaki veri de silinir.
  await attempt(() => container.read(widgetPublisherProvider)?.clear());
  await attempt(() => container.read(lastVehicleProvider).forget());
  // Router giriş ekranına yönlendirir ve araç seçimini kapatır.
  await container.read(authControllerProvider.notifier).logout();
}
