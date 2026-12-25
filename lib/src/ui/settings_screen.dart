/// Ayarlar: araç görünümü (model/renk), tema, bildirimler, güvenlik ve
/// gizlilik, widget'lar, hesap / çıkış.
library;

import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlidingSegmentedControl, CupertinoSwitch;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../notifications/notification_providers.dart';
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/car_stage.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_dialog.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import 'api_profile_providers.dart';
import 'appearance/appearance_providers.dart';
import 'appearance/car_catalog.dart';
import 'auto_connect_host.dart';
import 'sign_out.dart';
import 'ui_utils.dart';

/// "Widget'lar" bilgi satırı: nasıl eklenir + tazelik notu.
String widgetHelpText(TargetPlatform platform) {
  final how = platform == TargetPlatform.iOS
      ? "Ana ekranda boş bir yere uzun basın › + › openTO66. Kilit "
            "ekranı için kilit ekranına uzun basıp Özelleştir › Widget ekle."
      : "Ana ekranda boş bir yere uzun basın › Widget'lar › openTO66 "
            "(küçük 2×2 ve orta 4×2).";
  return "$how Widget yalnızca gösterir ve dokununca uygulamayı açar. "
      "Uygulama açıldığında ve arka plan kontrollerinde güncellenir; "
      "2 saatten eski veri soluk görünür.";
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final ok = await showGlassDialog<bool>(
      context,
      builder: (ctx) => GlassDialog(
        title: 'Çıkış yapılsın mı?',
        content: Text(
          'Bu telefondaki oturum kapatılır ve araç bağlantısı kesilir.',
          textAlign: TextAlign.center,
          style: ctx.tokens.dialogMessage,
        ),
        actions: [
          GlassDialogButton(
            autofocus: true,
            label: 'Vazgeç',
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          GlassDialogButton(
            primary: true,
            destructive: true,
            label: 'Çıkış yap',
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (ok != true) return;

    if (!context.mounted) return;
    await signOut(ProviderScope.containerOf(context, listen: false));
  }

  static String _authLabel(AuthStatus s) => switch (s) {
    AuthStatus.authenticated => 'Açık',
    AuthStatus.authenticating => 'Giriş yapılıyor',
    AuthStatus.unauthenticated => 'Kapalı',
    AuthStatus.unknown => 'Yükleniyor',
    AuthStatus.error => 'Hata',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final auth = ref.watch(authControllerProvider);
    final canPop = Navigator.of(context).canPop();
    return ScreenScaffold(
      showNav: canPop,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
          child: Text('Ayarlar', style: t.largeTitle),
        ),

        // --- Araç görünümü ---
        const _AppearanceCard(),

        // --- Görünüm (tema) ---
        const SectionLabel('Görünüm'),
        const _ThemeModeCard(),

        // --- Bildirimler ---
        const SectionLabel('Bildirimler'),
        GroupedList(
          children: [
            ListRow(
              key: const Key('notifications_row'),
              icon: CupertinoIcons.bell_fill,
              iconColor: t.blue,
              title: 'Bildirimler',
              subtitle: 'Şarj, batarya ve güncelleme uyarıları',
              value: ref.watch(notificationPrefsProvider).enabled
                  ? 'Açık'
                  : 'Kapalı',
              chevron: true,
              onTap: () => context.push(AppRoutes.notifications),
            ),
          ],
        ),

        // --- API ---
        const SectionLabel('API'),
        GroupedList(
          children: [
            ListRow(
              key: const Key('api_row'),
              icon: CupertinoIcons.doc_text_fill,
              iconColor: t.blue,
              title: 'API dosyası',
              subtitle: 'Sunucu bilgileri bu dosyadan okunur',
              value: ref.watch(apiProfileProvider) == null ? 'Yok' : 'Etkin',
              chevron: true,
              onTap: () => context.push(AppRoutes.api),
            ),
          ],
        ),

        // --- Dijital anahtar ---
        const SectionLabel('Dijital anahtar'),
        GroupedList(
          children: [
            ListRow(
              key: const Key('auto_connect_row'),
              icon: CupertinoIcons.bluetooth,
              iconColor: RowIconColors.key,
              title: 'Yakınken bağlan',
              subtitle: 'Uygulama açıkken araca kendiliğinden bağlanır',
              trailing: CupertinoSwitch(
                value: ref.watch(autoConnectProvider),
                activeTrackColor: context.tokens.green,
                onChanged: (_) =>
                    ref.read(autoConnectProvider.notifier).toggle(),
              ),
              onTap: ref.read(autoConnectProvider.notifier).toggle,
            ),
          ],
        ),

        // --- Gizlilik ---
        const SectionLabel('Gizlilik'),
        const NoteCard(
          icon: CupertinoIcons.lock_fill,
          text:
              'Araç ve hesap bilgileriniz bu telefonda korunur; araç konumunuz '
              'yalnızca siz istediğinizde harita uygulamanızda açılır. Bu uygulama '
              'araç üreticisinin resmi uygulaması değildir.',
        ),

        // --- Widget'lar ---
        const SectionLabel("Widget'lar"),
        NoteCard(
          key: const Key('widgets_info'),
          icon: CupertinoIcons.square_grid_2x2_fill,
          iconColor: t.blue,
          text: widgetHelpText(defaultTargetPlatform),
        ),

        // --- Hesap ---
        const SectionLabel('Hesap'),
        GroupedList(
          children: [
            ListRow(
              icon: CupertinoIcons.person_fill,
              iconColor: RowIconColors.neutral,
              title: 'Oturum',
              value: _authLabel(auth.status),
            ),
            ListRow(
              key: const Key('logout_button'),
              icon: CupertinoIcons.arrow_right_square_fill,
              iconColor: RowIconColors.danger,
              title: 'Çıkış yap',
              titleColor: t.red,
              onTap: () => _logout(context, ref),
            ),
          ],
        ),
      ],
    );
  }
}

/// Model segmenti + araç önizleme + 7 renk dairesi.
class _AppearanceCard extends ConsumerWidget {
  const _AppearanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final model = ref.watch(carModelProvider);
    final color = ref.watch(carColorProvider);

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: CupertinoSlidingSegmentedControl<CarModel>(
                key: const Key('car_model_segment'),
                groupValue: model,
                backgroundColor: t.fill,
                thumbColor: t.segmentThumb,
                children: {
                  for (final m in CarModel.values)
                    m: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(m.displayName, style: t.segmentLabel),
                    ),
                },
                onValueChanged: (m) {
                  if (m != null) selectCarModel(ref, m);
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: CarStage(model: model, color: color, height: 176, bleed: 0),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
            child: Row(
              children: [
                for (final c in model.colors)
                  Expanded(
                    child: _Swatch(
                      spec: c,
                      selected: c.id == color.id,
                      onTap: () => ref
                          .read(carColorChoiceProvider.notifier)
                          .select(c.id),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final CarColorSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      selected: selected,
      label: spec.name,
      excludeSemantics: true,
      child: GestureDetector(
        key: Key('car_color_${spec.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Seçili halka: mavi 2 px, daireden 3 px dışarıda.
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? t.blue : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: spec.swatch,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: t.isDark
                        ? const Color.fromRGBO(255, 255, 255, .28)
                        : const Color.fromRGBO(0, 0, 0, .18),
                    width: 1,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                spec.name,
                maxLines: 1,
                style: selected ? t.swatchLabelSelected : t.swatchLabel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sistem / Açık / Koyu.
class _ThemeModeCard extends ConsumerWidget {
  const _ThemeModeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final mode = ref.watch(themeModeProvider);
    const labels = {
      ThemeMode.system: 'Sistem',
      ThemeMode.light: 'Açık',
      ThemeMode.dark: 'Koyu',
    };
    return GlassCard(
      padding: const EdgeInsets.all(10),
      child: SizedBox(
        width: double.infinity,
        child: CupertinoSlidingSegmentedControl<ThemeMode>(
          key: const Key('theme_mode_segment'),
          groupValue: mode,
          backgroundColor: t.fill,
          thumbColor: t.segmentThumb,
          children: {
            for (final e in labels.entries)
              e.key: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(e.value, style: t.segmentLabel),
              ),
          },
          onValueChanged: (m) {
            if (m != null) ref.read(themeModeProvider.notifier).set(m);
          },
        ),
      ),
    );
  }
}
