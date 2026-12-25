/// Alt menülü kabuk: Araç · Şarj · Rota · Sürüşler · Diğer.
///
/// Sekmeler durumlarını korur. Sistem geri tuşu önce Araç sekmesine döner.
/// Komut sonuçları (kilit, bagaj, klima) hangi ekranda olunursa olunsun burada
/// bir kez gösterilir.
library;

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../charging/charge_estimator.dart' show ChargePhase;
import '../charging/charging_providers.dart' show chargeSnapshotProvider;
import '../cloud/cloud_providers.dart';
import '../theme/app_theme.dart';
import 'climate_control.dart';
import 'quick_command.dart';

/// Menü sekmesi.
class AppTab {
  const AppTab(this.id, this.label, this.icon);

  final String id;
  final String label;
  final IconData icon;
}

const appTabs = [
  AppTab('car', 'Araç', CupertinoIcons.car_detailed),
  AppTab('charge', 'Şarj', CupertinoIcons.bolt_fill),
  AppTab('route', 'Rota', CupertinoIcons.location_north_fill),
  AppTab('trips', 'Sürüşler', CupertinoIcons.speedometer),
  AppTab('more', 'Diğer', CupertinoIcons.square_grid_2x2_fill),
];

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void show(String? text) {
      if (text == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }

    ref.listen(quickCommandProvider, (a, b) {
      if (a?.noticeId != b.noticeId) show(b.notice);
    });
    ref.listen(climateControlProvider, (a, b) {
      if (a?.noticeId != b.noticeId) show(b.notice);
    });

    final charging =
        ref.watch(chargeSnapshotProvider.select((s) => s?.phase)) ==
        ChargePhase.charging;
    final updates = ref.watch(
      otaStatusProvider.select((s) => s.valueOrNull?.totalUpdates ?? 0),
    );

    return BackButtonListener(
      onBackButtonPressed: () async {
        // Üstte başka bir ekran varsa geri tuşu onundur.
        if (ModalRoute.of(context)?.isCurrent != true) return false;
        if (shell.currentIndex == 0) return false;
        shell.goBranch(0);
        return true;
      },
      child: Scaffold(
        extendBody: true,
        backgroundColor: Colors.transparent,
        body: shell,
        bottomNavigationBar: GlassTabBar(
          index: shell.currentIndex,
          badges: {
            if (charging) 'charge': context.tokens.green,
            if (updates > 0) 'more': context.tokens.orange,
          },
          onSelect: (i) {
            HapticFeedback.selectionClick();
            // Açık sekmeye yeniden dokunmak başa döndürür.
            shell.goBranch(i, initialLocation: i == shell.currentIndex);
          },
        ),
      ),
    );
  }
}

/// Yüzen cam menü çubuğu.
class GlassTabBar extends StatelessWidget {
  const GlassTabBar({
    super.key,
    required this.index,
    required this.onSelect,
    this.badges = const {},
  });

  final int index;
  final ValueChanged<int> onSelect;

  /// Sekme kimliği → küçük nokta rengi.
  final Map<String, Color> badges;

  static const double height = 62;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    final radius = BorderRadius.circular(24);
    // Dar tutamaçlı (hareketle gezinme) telefonlarda çubuk tutamacın hemen
    // üstüne oturur; üç tuşlu gezinmede tuşların tamamen üstünde kalır.
    final bottom = inset <= 0
        ? 10.0
        : inset <= 34
        ? math.max(inset - 6, 10.0)
        : inset + 6;
    return Container(
      padding: EdgeInsets.fromLTRB(14, 14, 14, bottom),
      // İçerik çubuğun ve sistem tuşlarının arkasında kaybolsun.
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [t.bgBottom.withValues(alpha: 0), t.bgBottom],
          stops: const [0, .72],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: t.isDark ? .45 : .12),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              height: height,
              decoration: BoxDecoration(
                color: t.sheet.withValues(alpha: t.isDark ? .78 : .82),
                borderRadius: radius,
                border: Border.all(color: t.cardStroke, width: .5),
              ),
              child: Row(
                children: [
                  for (final (i, tab) in appTabs.indexed)
                    Expanded(
                      child: _TabItem(
                        key: Key('tab_${tab.id}'),
                        tab: tab,
                        selected: i == index,
                        badge: badges[tab.id],
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    super.key,
    required this.tab,
    required this.selected,
    required this.badge,
    required this.onTap,
  });

  final AppTab tab;
  final bool selected;
  final Color? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final color = selected ? t.blue : t.label2;
    return Semantics(
      button: true,
      selected: selected,
      label: tab.label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? t.blue.withValues(alpha: .14)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(tab.icon, size: 20, color: color),
                ),
                if (badge != null)
                  Positioned(
                    right: 7,
                    top: 1,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: badge,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              tab.label,
              maxLines: 1,
              style: t.quickLabel.copyWith(
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
