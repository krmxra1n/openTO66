// README'nin başındaki görsel: eşit boyda dört telefon ve altlarında, telefon
// aralarına ortalanmış üç saat. `screenshot_test.dart` üretir.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Vitrindeki tek ekran.
class BannerShot {
  const BannerShot(
    this.caption,
    this.image, {
    this.clock = '',
    this.dark = false,
  });

  final String caption;
  final ui.Image image;

  /// Telefonun üst çubuğundaki saat.
  final String clock;
  final bool dark;
}

const _bezel = Color(0xFF05070B);
const _rim = Color(0xFF56627A);
const _shadow = [
  BoxShadow(color: Color(0x80000000), blurRadius: 30, offset: Offset(0, 14)),
];

class ReadmeBanner extends StatelessWidget {
  const ReadmeBanner({super.key, required this.phones, required this.watches});

  static const Size size = Size(1000, 768);

  final List<BannerShot> phones;
  final List<BannerShot> watches;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Container(
      padding: const EdgeInsets.fromLTRB(40, 40, 40, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2B3D5F), Color(0xFF111A2B)],
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final s in phones)
                _Captioned(s.caption, width: 200, child: _Phone(s)),
            ],
          ),
          const SizedBox(height: 30),
          // Saatin ortası, üstündeki iki telefonun arasına gelir.
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final s in watches)
                _Captioned(s.caption, width: 240, child: _Watch(s)),
            ],
          ),
        ],
      ),
    ),
  );
}

class _Captioned extends StatelessWidget {
  const _Captioned(this.caption, {required this.width, required this.child});

  final String caption;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Column(
      children: [
        child,
        const SizedBox(height: 14),
        Text(
          caption,
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            height: 1.2,
            fontWeight: FontWeight.w500,
            color: Color(0xFFDDE5F2),
          ),
        ),
      ],
    ),
  );
}

class _Phone extends StatelessWidget {
  const _Phone(this.shot);

  final BannerShot shot;

  @override
  Widget build(BuildContext context) {
    final ink = shot.dark ? Colors.white : Colors.black;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: _bezel,
        borderRadius: BorderRadius.circular(34),
        border: Border.all(color: _rim, width: 1.5),
        boxShadow: _shadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(27),
        child: AspectRatio(
          aspectRatio: 390 / 844,
          child: FittedBox(
            child: SizedBox(
              width: 390,
              height: 844,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RawImage(
                    image: shot.image,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                  ),
                  Positioned(
                    top: 17,
                    left: 38,
                    child: Text(
                      shot.clock,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 17,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 13,
                    left: 139,
                    child: Container(
                      width: 112,
                      height: 31,
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 21,
                    right: 36,
                    child: Container(
                      width: 27,
                      height: 13,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: ink.withValues(alpha: 0.4)),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: ink,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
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

class _Watch extends StatelessWidget {
  const _Watch(this.shot);

  final BannerShot shot;

  @override
  Widget build(BuildContext context) => Container(
    width: 176,
    height: 176,
    padding: const EdgeInsets.all(7),
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: _bezel,
      border: Border.all(color: _rim, width: 1.5),
      boxShadow: _shadow,
    ),
    child: ClipOval(
      child: RawImage(
        image: shot.image,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    ),
  );
}
