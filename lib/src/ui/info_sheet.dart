/// Salt okunur ayrıntı alt sayfası (lastikler, araç durumu gibi).
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/grouped_list.dart';

/// Başlık + (etiket, değer) satırları gösteren cam alt sayfa.
Future<void> showInfoSheet(
  BuildContext context, {
  required String title,
  required List<(String, String)> rows,
  String? footnote,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    isScrollControlled: true,
    barrierColor: const Color(0x61000000),
    builder: (ctx) {
      final t = ctx.tokens;
      const r = BorderRadius.vertical(top: Radius.circular(24));
      return ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.sheet,
              borderRadius: r,
              border: Border.all(color: t.cardStroke, width: 0.5),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 5,
                        decoration: BoxDecoration(
                          color: t.label3,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(title, textAlign: TextAlign.center, style: t.navTitle),
                    const SizedBox(height: 14),
                    Flexible(
                      child: SingleChildScrollView(
                        child: GroupedList(
                          inset: 14,
                          children: [
                            for (final (label, value) in rows)
                              ListRow(title: label, value: value),
                          ],
                        ),
                      ),
                    ),
                    if (footnote != null) ...[
                      const SizedBox(height: 10),
                      Text(footnote, style: t.rowSub),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
