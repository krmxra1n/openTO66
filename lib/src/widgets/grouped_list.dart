/// Gruplu (inset grouped) liste: cam kart içinde satırlar (spec §5).
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass_card.dart';

/// Satırları 0.5 px ayırıcıyla (soldan [inset] girintili) dizen cam kart.
class GroupedList extends StatelessWidget {
  const GroupedList({super.key, required this.children, this.inset = 56});

  final List<Widget> children;

  /// İkonlu satırlarda 56, ikonsuzlarda 14.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(
          Padding(
            padding: EdgeInsets.only(left: inset),
            child: Container(height: 0.5, color: t.separator),
          ),
        );
      }
      items.add(children[i]);
    }
    return GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
    );
  }
}

/// Renkli 30×30 ikon kutusu (radius 8, beyaz ikon 16).
class RowIconBox extends StatelessWidget {
  const RowIconBox({super.key, required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 16, color: Colors.white),
    );
  }
}

/// Liste satırı. [onTap] verilirse dokunma geri bildirimi (iOS tarzı vurgu) olur.
class ListRow extends StatefulWidget {
  const ListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor = RowIconColors.neutral,
    this.leading,
    this.value,
    this.tag,
    this.trailing,
    this.chevron = false,
    this.onTap,
    this.titleColor,
    this.subtitleMaxLines,
  });

  final String title;
  final String? subtitle;

  /// Renkli ikon kutusu (verilirse sol başa konur).
  final IconData? icon;
  final Color iconColor;

  /// İkon kutusu yerine özel öncü widget.
  final Widget? leading;

  /// Sağda `label2` değer metni (bilgi satırı).
  final String? value;

  /// Başlık yanında küçük turuncu etiket (örn. "Doğrulanmadı").
  final String? tag;
  final Widget? trailing;

  /// Sağda `chevron_right` (label3, 14).
  final bool chevron;
  final VoidCallback? onTap;
  final Color? titleColor;

  /// null = sınırsız satır (uzun açıklamalar için).
  final int? subtitleMaxLines;

  @override
  State<ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<ListRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final w = widget;

    final titleWidget = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: w.title,
            style: t.rowTitle.copyWith(color: w.titleColor),
          ),
          if (w.tag != null) ...[
            const TextSpan(text: '  '),
            TextSpan(text: w.tag, style: t.tag),
          ],
        ],
      ),
    );

    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          if (w.leading != null) ...[
            w.leading!,
            const SizedBox(width: 12),
          ] else if (w.icon != null) ...[
            RowIconBox(icon: w.icon!, color: w.iconColor),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                titleWidget,
                if (w.subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(
                      w.subtitle!,
                      style: t.rowSub,
                      maxLines: w.subtitleMaxLines,
                      overflow: w.subtitleMaxLines == null
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
          if (w.value != null) ...[
            const SizedBox(width: 12),
            // Değer ekran genişliğinin en fazla %48'i kadar yer alır; sağa yaslı.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .48,
              ),
              child: Text(
                w.value!,
                style: t.rowValue,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
              ),
            ),
          ],
          if (w.trailing != null) ...[const SizedBox(width: 10), w.trailing!],
          if (w.chevron) ...[
            const SizedBox(width: 8),
            Icon(CupertinoIcons.chevron_right, size: 14, color: t.label3),
          ],
        ],
      ),
    );

    if (w.onTap == null) return row;

    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: w.onTap,
        child: ColoredBox(
          color: _down ? t.fill : Colors.transparent,
          child: row,
        ),
      ),
    );
  }
}
