/// iOS tarzı cam diyalog kabuğu + diyalog butonu. Onay diyaloglarının ortak
/// görünümüdür; davranışı çağıran taraf belirler.
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Cam diyalog gösterir. [barrierDismissible] varsayılan KAPALI (dışarı
/// dokunmak iptal etmez; iptal açık bir düğmeyle yapılır).
Future<T?> showGlassDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = false,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: const Color(0x61000000),
    builder: builder,
  );
}

/// Diyalog kabuğu: başlık, içerik ve yan yana düğmeler.
class GlassDialog extends StatelessWidget {
  const GlassDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  final String title;
  final Widget content;

  /// Genellikle [GlassDialogButton]; eşit genişlikte yan yana dizilir.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final r = BorderRadius.circular(22);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: ClipRRect(
          borderRadius: r,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.sheet,
                borderRadius: r,
                border: Border.all(color: t.cardStroke, width: 0.5),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: t.dialogTitle,
                    ),
                    const SizedBox(height: 10),
                    Flexible(child: SingleChildScrollView(child: content)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(child: actions[i]),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Diyalog düğmesi. [primary] mavi dolgu; aksi hâlde `fill` zemin + mavi yazı.
/// [destructive] kırmızı vurgu. `onPressed == null` → pasif.
class GlassDialogButton extends StatelessWidget {
  const GlassDialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.destructive = false,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool destructive;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = destructive ? t.red : t.blue;
    final enabled = onPressed != null;
    final bg = primary ? accent : t.fill;
    final fg = primary ? Colors.white : accent;
    return CupertinoButton(
      autofocus: autofocus,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      minimumSize: const Size.fromHeight(46),
      color: bg,
      disabledColor: primary ? accent.withValues(alpha: .35) : t.fill,
      borderRadius: BorderRadius.circular(14),
      onPressed: onPressed,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.rowTitle.copyWith(
          fontSize: 16,
          color: enabled ? fg : fg.withValues(alpha: .6),
        ),
      ),
    );
  }
}
