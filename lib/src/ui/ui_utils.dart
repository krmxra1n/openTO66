/// Ekranlar arası ortak yardımcılar: hata metni, biçimleme, ekran kabuğu,
/// async gövdesi.
library;

import 'package:flutter/cupertino.dart'
    show
        CupertinoActivityIndicator,
        CupertinoIcons,
        CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/ble_errors.dart';
import '../cloud/api_client.dart';
import '../cloud/climate_grpc.dart';
import '../cloud/map_url_parser.dart';
import '../cloud/models.dart';
import '../core/api_profile.dart';
import '../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/nav_bar.dart';
import '../widgets/primary_button.dart';
import '../widgets/reveal.dart';

/// Kullanıcıya gösterilebilir (Türkçe, hassas veri içermeyen) hata metni.
/// Bilinmeyen hatalarda yalnızca türü yazılır; içerik sızdırılmaz.
String friendlyError(Object error) {
  if (error is ApiException) return error.message;
  if (error is ApiFeatureMissingException) {
    return ApiFeatureMissingException.message;
  }
  if (error is ClimateException) return error.message;
  if (error is RouteShareException) return error.message;
  if (error is BleProtocolException) return error.message;
  if (error is StateError) return error.message;
  if (error is ArgumentError) return 'Geçersiz değer girildi.';
  return 'Beklenmeyen bir hata oluştu. Lütfen yeniden deneyin.';
}

/// Türkçe ondalık (virgül) biçimi: 17.1 → "17,1".
String fmtNum(double v, {int digits = 0}) {
  final s = digits == 0 ? v.round().toString() : v.toStringAsFixed(digits);
  return s.replaceAll('.', ',');
}

/// Binlik ayraçlı tam sayı + birim: 24518 → "24.518 km".
String fmtOdometer(UnitValue v) {
  final digits = v.value.round().toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => '.',
  );
  return '$digits ${v.unit}';
}

/// Değer + birim (örn. "420 km"). Boşsa "—".
String fmtUnit(UnitValue? v, {int digits = 0}) {
  if (v == null) return '—';
  return '${fmtNum(v.value, digits: digits)} ${v.unit}';
}

String fmtPercent(int? v) => v == null ? '—' : '%$v';

String fmtBool(bool v, {String yes = 'Evet', String no = 'Hayır'}) =>
    v ? yes : no;

/// "az önce", "5 dk önce", "3 sa önce", "2 gün önce".
String fmtAgo(DateTime then, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(then);
  if (d.inSeconds < 60) return 'az önce';
  if (d.inMinutes < 60) return '${d.inMinutes} dk önce';
  if (d.inHours < 24) return '${d.inHours} sa önce';
  return '${d.inDays} gün önce';
}

/// Standart ekran kabuğu: [AppBackground] + şeffaf [Scaffold] + kaydırılabilir
/// gövde (yatay dolgu 18). Üst gezinme çubuğu gövdenin ilk öğesidir.
class ScreenScaffold extends StatelessWidget {
  const ScreenScaffold({
    super.key,
    required this.children,
    this.title,
    this.tabTitle,
    this.navTrailing,
    this.showNav = true,
    this.showBack = true,
    this.onRefresh,
    this.bottom,
    this.fadeBottom = true,
    this.slivers = const [],
  });

  /// Gezinme başlığı (17/600). Büyük başlıklı ekranlarda null bırakılır.
  final String? title;

  /// Alt menü sekmesinin büyük başlığı; verilirse geri düğmesi olmaz.
  final String? tabTitle;
  final Widget? navTrailing;
  final bool showNav;
  final bool showBack;

  /// Verilirse iOS tarzı "çekerek yenile".
  final Future<void> Function()? onRefresh;

  /// Gövdenin altında sabit duran alan (ör. birincil buton).
  final Widget? bottom;
  final bool fadeBottom;
  final List<Widget> children;

  /// [children]'dan sonra eklenen tembel (lazy) sliver'lar (ör. uzun listeler
  /// için `SliverList.builder`). Aynı yatay dolguyla sarılır.
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomPad = (bottom == null ? 34 : 16) + bottomInset;
    final scroll = CustomScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        if (onRefresh != null)
          CupertinoSliverRefreshControl(onRefresh: onRefresh),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            18,
            4,
            18,
            slivers.isEmpty ? bottomPad : 0,
          ),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (tabTitle != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 4, 0, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tabTitle!,
                          style: context.tokens.largeTitle,
                        ),
                      ),
                      ?navTrailing,
                    ],
                  ),
                )
              else if (showNav)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: AppNavBar(
                    title: title,
                    showBack: showBack,
                    trailing: navTrailing,
                  ),
                ),
              for (final (i, c) in children.indexed)
                Reveal(
                  // Öğenin kendi anahtarı korunur (durumu kaybolmasın).
                  key: c.key == null ? null : ValueKey(c.key),
                  index: i,
                  child: c,
                ),
            ]),
          ),
        ),
        for (final s in slivers)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            sliver: s,
          ),
        if (slivers.isNotEmpty)
          SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
      ],
    );

    return AppBackground(
      fadeBottom: fadeBottom && bottom == null,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: bottom == null
              ? scroll
              : Column(
                  children: [
                    Expanded(child: scroll),
                    bottom!,
                  ],
                ),
        ),
      ),
    );
  }
}

/// `AsyncValue` için yükleniyor / hata (elle yenile) / veri gövdesi.
/// OTOMATİK yeniden deneme YOKTUR; yalnızca kullanıcı "Yenile" ile tetikler.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
  });

  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data) builder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return value.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: CupertinoActivityIndicator(radius: 12)),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        child: Column(
          children: [
            Icon(
              CupertinoIcons.exclamationmark_triangle_fill,
              color: t.red,
              size: 28,
            ),
            const SizedBox(height: 10),
            Text(
              friendlyError(e),
              textAlign: TextAlign.center,
              style: t.bodySecondary,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              PillButton(
                label: 'Yenile',
                icon: CupertinoIcons.arrow_clockwise,
                filled: false,
                onPressed: onRetry,
              ),
            ],
          ],
        ),
      ),
      data: (d) => builder(context, d),
    );
  }
}

/// Bölümler arası standart boşluk.
const Widget gap12 = SizedBox(height: 12);
const Widget gap16 = SizedBox(height: 16);
