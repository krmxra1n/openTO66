/// Not / uyarı kartı ve bölüm etiketi.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass_card.dart';

/// İkon + açıklama metni; isteğe bağlı sağ alt eylem bağlantısı.
class NoteCard extends StatelessWidget {
  const NoteCard({
    super.key,
    required this.text,
    this.icon = CupertinoIcons.info_circle_fill,
    this.iconColor,
    this.tint,
    this.actionLabel,
    this.onAction,
    this.title,
  });

  final String text;
  final IconData icon;

  /// Varsayılan turuncu.
  final Color? iconColor;

  /// Kart zeminini tonlamak için (ör. kırmızı uyarı).
  final Color? tint;
  final String? title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = iconColor ?? t.orange;
    return GlassCard(
      color: tint == null
          ? null
          : Color.alphaBlend(tint!.withValues(alpha: .10), t.card),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      title!,
                      style: t.rowTitle.copyWith(color: accent),
                    ),
                  ),
                Text(text, style: t.note),
                if (actionLabel != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onAction,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          actionLabel!,
                          style: t.rowTitle.copyWith(
                            fontSize: 13,
                            color: t.blue,
                          ),
                        ),
                      ),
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

/// Bölüm etiketi: 13/600 label2, BÜYÜK HARF YOK.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.padding});

  final String text;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(text, style: context.tokens.sectionLabel),
    );
  }
}
