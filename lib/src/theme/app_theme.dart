/// iOS-native his veren açık/koyu tema + `AppTokens`.
///
///  * iOS'ta `fontFamily` verilmez (SF Pro); diğer platformlarda `Inter`.
///  * Material ripple/splash bastırılır; renkler token'lardan gelir.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Satır ikon kutusu renkleri (iki temada aynı) — spec §3.
class RowIconColors {
  RowIconColors._();

  static const Color key = Color(0xFF5E5CE6);
  static const Color climate = Color(0xFF32ADE6);
  static const Color route = Color(0xFFFF9500);
  static const Color software = Color(0xFF34C759);
  static const Color neutral = Color(0xFF8E8E93);
  static const Color location = Color(0xFF007AFF);
  static const Color danger = Color(0xFFFF3B30);
}

/// Tema token'ları (spec §3). `context.tokens` ile okunur.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.isDark,
    required this.fontFamily,
    required this.bgTop,
    required this.bgMid,
    required this.bgBottom,
    required this.glow,
    required this.glowAccent,
    required this.label,
    required this.label2,
    required this.label3,
    required this.card,
    required this.cardStroke,
    required this.separator,
    required this.button,
    required this.buttonStroke,
    required this.buttonShadow,
    required this.fill,
    required this.track,
    required this.blue,
    required this.green,
    required this.orange,
    required this.red,
    required this.floorShadow,
    required this.sheet,
  });

  final bool isDark;

  /// iOS'ta null (SF Pro), diğerlerinde 'Inter'.
  final String? fontFamily;

  // Arka plan gradyanı + glow
  final Color bgTop;
  final Color bgMid;
  final Color bgBottom;
  final Color glow;

  /// Yalnız koyu modda sağ üst ek glow (açıkta tamamen saydam).
  final Color glowAccent;

  // Yazı renkleri
  final Color label;
  final Color label2;
  final Color label3;

  // Yüzeyler
  final Color card;
  final Color cardStroke;
  final Color separator;
  final Color button;
  final Color buttonStroke;
  final List<BoxShadow> buttonShadow;
  final Color fill;
  final Color track;

  // Vurgu
  final Color blue;
  final Color green;
  final Color orange;
  final Color red;

  final Color floorShadow;

  /// Diyalog / alt sayfa zemini (kartın daha opak hali).
  final Color sheet;

  static AppTokens light({String? fontFamily}) => AppTokens(
    isDark: false,
    fontFamily: fontFamily,
    bgTop: const Color(0xFFF6F8FB),
    bgMid: const Color(0xFFEEF1F6),
    bgBottom: const Color(0xFFE8ECF2),
    glow: const Color.fromRGBO(255, 255, 255, .95),
    glowAccent: const Color(0x00000000),
    label: const Color(0xFF000000),
    label2: const Color.fromRGBO(60, 60, 67, .62),
    label3: const Color.fromRGBO(60, 60, 67, .36),
    card: const Color.fromRGBO(255, 255, 255, .78),
    cardStroke: const Color.fromRGBO(0, 0, 0, .06),
    separator: const Color.fromRGBO(60, 60, 67, .12),
    button: const Color.fromRGBO(255, 255, 255, .86),
    buttonStroke: const Color.fromRGBO(0, 0, 0, .07),
    buttonShadow: const [
      BoxShadow(
        color: Color.fromRGBO(30, 40, 60, .10),
        offset: Offset(0, 6),
        blurRadius: 18,
      ),
      BoxShadow(
        color: Color.fromRGBO(30, 40, 60, .06),
        offset: Offset(0, 1),
        blurRadius: 2,
      ),
    ],
    fill: const Color.fromRGBO(118, 118, 128, .12),
    track: const Color.fromRGBO(118, 118, 128, .16),
    blue: const Color(0xFF007AFF),
    green: const Color(0xFF34C759),
    orange: const Color(0xFFFF9500),
    red: const Color(0xFFFF3B30),
    floorShadow: const Color.fromRGBO(20, 28, 40, .30),
    sheet: const Color.fromRGBO(255, 255, 255, .94),
  );

  static AppTokens dark({String? fontFamily}) => AppTokens(
    isDark: true,
    fontFamily: fontFamily,
    bgTop: const Color(0xFF05080F),
    bgMid: const Color(0xFF070B14),
    bgBottom: const Color(0xFF04060B),
    glow: const Color.fromRGBO(80, 140, 255, .22),
    glowAccent: const Color.fromRGBO(46, 92, 170, .30),
    label: const Color(0xFFFFFFFF),
    label2: const Color.fromRGBO(235, 235, 245, .62),
    label3: const Color.fromRGBO(235, 235, 245, .32),
    card: const Color.fromRGBO(28, 33, 44, .62),
    cardStroke: const Color.fromRGBO(255, 255, 255, .07),
    separator: const Color.fromRGBO(84, 84, 88, .5),
    button: const Color.fromRGBO(44, 50, 64, .66),
    buttonStroke: const Color.fromRGBO(255, 255, 255, .08),
    buttonShadow: const [
      BoxShadow(
        color: Color.fromRGBO(0, 0, 0, .45),
        offset: Offset(0, 8),
        blurRadius: 22,
      ),
    ],
    fill: const Color.fromRGBO(118, 118, 128, .24),
    track: const Color.fromRGBO(118, 118, 128, .28),
    blue: const Color(0xFF0A84FF),
    green: const Color(0xFF30D158),
    orange: const Color(0xFFFF9F0A),
    red: const Color(0xFFFF453A),
    floorShadow: const Color.fromRGBO(0, 0, 0, .75),
    sheet: const Color.fromRGBO(34, 40, 53, .96),
  );

  /// Segment seçici dolgusu / ikinci katman zemin (koyu: #636366 thumb).
  Color get segmentThumb => isDark ? const Color(0xFF636366) : Colors.white;

  @override
  AppTokens copyWith({String? fontFamily, Color? blue}) => AppTokens(
    isDark: isDark,
    fontFamily: fontFamily ?? this.fontFamily,
    bgTop: bgTop,
    bgMid: bgMid,
    bgBottom: bgBottom,
    glow: glow,
    glowAccent: glowAccent,
    label: label,
    label2: label2,
    label3: label3,
    card: card,
    cardStroke: cardStroke,
    separator: separator,
    button: button,
    buttonStroke: buttonStroke,
    buttonShadow: buttonShadow,
    fill: fill,
    track: track,
    blue: blue ?? this.blue,
    green: green,
    orange: orange,
    red: red,
    floorShadow: floorShadow,
    sheet: sheet,
  );

  @override
  AppTokens lerp(ThemeExtension<AppTokens>? other, double t) {
    if (other is! AppTokens) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppTokens(
      isDark: t < 0.5 ? isDark : other.isDark,
      fontFamily: t < 0.5 ? fontFamily : other.fontFamily,
      bgTop: c(bgTop, other.bgTop),
      bgMid: c(bgMid, other.bgMid),
      bgBottom: c(bgBottom, other.bgBottom),
      glow: c(glow, other.glow),
      glowAccent: c(glowAccent, other.glowAccent),
      label: c(label, other.label),
      label2: c(label2, other.label2),
      label3: c(label3, other.label3),
      card: c(card, other.card),
      cardStroke: c(cardStroke, other.cardStroke),
      separator: c(separator, other.separator),
      button: c(button, other.button),
      buttonStroke: c(buttonStroke, other.buttonStroke),
      buttonShadow:
          BoxShadow.lerpList(buttonShadow, other.buttonShadow, t) ??
          buttonShadow,
      fill: c(fill, other.fill),
      track: c(track, other.track),
      blue: c(blue, other.blue),
      green: c(green, other.green),
      orange: c(orange, other.orange),
      red: c(red, other.red),
      floorShadow: c(floorShadow, other.floorShadow),
      sheet: c(sheet, other.sheet),
    );
  }
}

/// Yazı ölçeği (spec §2). Her stil `fontFamily`yi kendisi taşır: iOS'ta null
/// (SF Pro), diğerlerinde Inter. Harf aralığı em → px çevrilmiştir.
extension AppText on AppTokens {
  TextStyle _s(
    double size,
    FontWeight weight, {
    double spacingEm = 0,
    Color? color,
    double? height,
    bool tabular = false,
  }) => TextStyle(
    fontFamily: fontFamily,
    fontSize: size,
    fontWeight: weight,
    letterSpacing: spacingEm * size,
    color: color ?? label,
    height: height,
    decoration: TextDecoration.none,
    fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
  );

  /// Ekran adı (Ayarlar, Araçlarım): 32/700.
  TextStyle get largeTitle =>
      _s(32, FontWeight.w700, spacingEm: -.025, height: 1.1);

  /// Araç modeli adı: 30/700.
  TextStyle get modelTitle =>
      _s(30, FontWeight.w700, spacingEm: -.025, height: 1.05);

  /// Gezinme başlığı: 17/600.
  TextStyle get navTitle => _s(17, FontWeight.w600, spacingEm: -.01);

  /// Alt başlık (Akıllı cihazım): 24/700.
  TextStyle get h3 => _s(24, FontWeight.w700, spacingEm: -.02);

  TextStyle get rowTitle => _s(15, FontWeight.w600, spacingEm: -.01);
  TextStyle get rowSub => _s(12, FontWeight.w400, color: label2);
  TextStyle get rowValue => _s(15, FontWeight.w400, color: label2);

  TextStyle get statValue =>
      _s(19, FontWeight.w600, spacingEm: -.02, tabular: true);
  TextStyle get statUnit => _s(12, FontWeight.w500, color: label2);
  TextStyle get statLabel => _s(11, FontWeight.w400, color: label2);

  /// Bölüm etiketi: 13/600 label2 (BÜYÜK HARF YOK).
  TextStyle get sectionLabel => _s(13, FontWeight.w600, color: label2);

  TextStyle get chipText => _s(12, FontWeight.w600, color: label2);
  TextStyle get quickLabel => _s(11, FontWeight.w500, color: label2);
  TextStyle get cmdLabel => _s(12, FontWeight.w500, color: label2);

  /// Not / açıklama metni.
  TextStyle get note => _s(12.5, FontWeight.w400, color: label2, height: 1.4);
  TextStyle get body => _s(14, FontWeight.w400);
  TextStyle get bodySecondary => _s(14, FontWeight.w400, color: label2);

  TextStyle get bigPercent =>
      _s(54, FontWeight.w700, spacingEm: -.04, height: 1.0, tabular: true);
  TextStyle get bigPercentUnit =>
      _s(24, FontWeight.w600, spacingEm: -.02, color: label2);
  TextStyle get rangeValue =>
      _s(26, FontWeight.w700, spacingEm: -.03, height: 1.1, tabular: true);
  TextStyle get rangeUnit => _s(15, FontWeight.w600, color: label2);

  TextStyle get dialNumber =>
      _s(84, FontWeight.w600, spacingEm: -.05, height: 1.0, tabular: true);
  TextStyle get dialDegree => _s(28, FontWeight.w500);
  TextStyle get inOutValue =>
      _s(20, FontWeight.w600, spacingEm: -.02, tabular: true);

  TextStyle get primaryLabel => _s(17, FontWeight.w600, color: Colors.white);
  TextStyle get pillLabel => _s(13, FontWeight.w600, color: Colors.white);
  TextStyle get swatchLabel => _s(10.5, FontWeight.w400, color: label2);
  TextStyle get swatchLabelSelected => _s(10.5, FontWeight.w600);
  TextStyle get tag => _s(10.5, FontWeight.w600, color: orange);
  TextStyle get dialogTitle => _s(17, FontWeight.w600, spacingEm: -.01);
  TextStyle get dialogMessage =>
      _s(13.5, FontWeight.w400, color: label2, height: 1.4);
  TextStyle get segmentLabel => _s(13, FontWeight.w600);
}

/// Bağlamdan token erişimi.
extension AppThemeContext on BuildContext {
  /// Tema uzantısı yoksa (ör. çıplak MaterialApp) parlaklığa göre varsayılan.
  AppTokens get tokens {
    final theme = Theme.of(this);
    return theme.extension<AppTokens>() ??
        (theme.brightness == Brightness.dark
            ? AppTokens.dark()
            : AppTokens.light());
  }
}

/// Tema üreticisi.
class AppTheme {
  AppTheme._();

  /// iOS'ta SF Pro (family verilmez); diğerlerinde Inter.
  static String? platformFont([TargetPlatform? platform]) =>
      (platform ?? defaultTargetPlatform) == TargetPlatform.iOS
      ? null
      : 'Inter';

  static ThemeData light({TargetPlatform? platform}) => _build(
    AppTokens.light(fontFamily: platformFont(platform)),
    Brightness.light,
  );

  static ThemeData dark({TargetPlatform? platform}) => _build(
    AppTokens.dark(fontFamily: platformFont(platform)),
    Brightness.dark,
  );

  static ThemeData _build(AppTokens t, Brightness brightness) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: t.blue,
      onPrimary: Colors.white,
      secondary: t.blue,
      onSecondary: Colors.white,
      error: t.red,
      onError: Colors.white,
      surface: t.isDark ? const Color(0xFF1C212C) : Colors.white,
      onSurface: t.label,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: t.fontFamily,
      scaffoldBackgroundColor: t.bgMid,
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      extensions: <ThemeExtension<dynamic>>[t],
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: t.label,
        displayColor: t.label,
        decorationColor: t.label,
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: t.blue,
        scaffoldBackgroundColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: t.isDark
            ? const Color(0xFF2C3240)
            : const Color(0xFF2B2F38),
        contentTextStyle: TextStyle(
          fontFamily: t.fontFamily,
          fontSize: 13.5,
          color: Colors.white,
          height: 1.35,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerColor: t.separator,
      dividerTheme: DividerThemeData(
        color: t.separator,
        thickness: 0.5,
        space: 0.5,
      ),
    );
  }
}
