/// Üst gezinme: solda yuvarlak geri butonu, ortada başlık, sağda isteğe bağlı eylem.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass_circle_button.dart';

class AppNavBar extends StatelessWidget {
  const AppNavBar({super.key, this.title, this.trailing, this.showBack = true});

  final String? title;

  /// Sağ üst eylem (genellikle 40'lık [GlassCircleButton]).
  final Widget? trailing;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 52),
              child: Text(
                title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.navTitle,
              ),
            ),
          if (showBack)
            Align(
              alignment: Alignment.centerLeft,
              child: GlassCircleButton(
                key: const Key('nav_back'),
                icon: CupertinoIcons.chevron_back,
                semanticLabel: 'Geri',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          if (trailing != null)
            Align(alignment: Alignment.centerRight, child: trailing),
        ],
      ),
    );
  }
}

/// Yenile eylemi (40'lık cam buton).
class RefreshNavButton extends StatelessWidget {
  const RefreshNavButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => GlassCircleButton(
    key: const Key('nav_refresh'),
    icon: CupertinoIcons.arrow_clockwise,
    semanticLabel: 'Yenile',
    iconSize: 18,
    onPressed: onPressed,
  );
}
