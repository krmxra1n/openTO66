/// Durum hapı: yükseklik 26, radius 13; `warn` varyantı turuncu (spec §5).
library;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.label,
    this.icon,
    this.warn = false,
    this.color,
  });

  final String label;
  final IconData? icon;

  /// Turuncu %16 zemin + turuncu yazı.
  final bool warn;

  /// Özel vurgu rengi (ör. kırmızı "Riskli"); verilirse `warn` gibi tonlanır.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = color ?? (warn ? t.orange : null);
    final fg = accent ?? t.label2;
    final bg = accent == null ? t.fill : accent.withValues(alpha: .16);
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: t.chipText.copyWith(color: fg),
          ),
        ],
      ),
    );
  }
}
