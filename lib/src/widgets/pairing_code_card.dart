/// Araç eşleştirme kodu kartı: şasi numarasının son 6 hanesi, büyük ve net.
///
/// Bu kod TELEFONUN Bluetooth eşleştirme penceresine girilmeden bağlantı
/// kurulamaz (araç ekranına girilmez). Pencere uygulamanın önüne geçtiği için
/// kod kopyalanabilir; kart kurulum ve eşleştirme sırasında her zaman gösterilir.
library;

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../theme/app_theme.dart';
import 'glass_card.dart';
import 'primary_button.dart';

class PairingCodeCard extends StatelessWidget {
  const PairingCodeCard({
    super.key,
    required this.code,
    this.active = false,
    this.done = false,
  });

  final String code;

  /// Araç şu anda kodu bekliyor: kart vurgulanır.
  final bool active;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = done ? t.green : t.blue;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: active ? accent : Colors.transparent,
          width: 2,
        ),
      ),
      child: GlassCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  done
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.bluetooth,
                  size: 18,
                  color: accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    done ? 'Eşleştirme tamamlandı' : 'Eşleştirme kodu',
                    style: t.rowTitle,
                  ),
                ),
                if (active) ...[
                  const CupertinoActivityIndicator(radius: 9),
                  const SizedBox(width: 10),
                ],
                if (!done)
                  PillButton(
                    key: const Key('pairing_code_copy'),
                    label: 'Kopyala',
                    filled: false,
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await Clipboard.setData(ClipboardData(text: code));
                      messenger
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(content: Text('Kod kopyalandı.')),
                        );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Semantics(
              label: 'Eşleştirme kodu: ${code.split('').join(' ')}',
              excludeSemantics: true,
              child: Row(
                key: const Key('pairing_code'),
                children: [
                  for (var i = 0; i < code.length; i++) ...[
                    if (i > 0) SizedBox(width: i == code.length ~/ 2 ? 14 : 6),
                    Expanded(
                      child: Container(
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: t.fill,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(code[i], style: t.h3),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!done) ...[
              const SizedBox(height: 14),
              const _Step(
                number: 1,
                text:
                    'Aracın ekranında Araç > Güvenlik > Erişim cihazı '
                    'bölümünü açıp Bağlan\'a dokunun.',
              ),
              const SizedBox(height: 8),
              _Step(
                number: 2,
                text: active
                    ? 'Telefonunuzda açılan Bluetooth eşleştirme penceresine '
                          'bu kodu girin. Pencereyi görmüyorsanız '
                          'bildirimlerinizi kontrol edin.'
                    : 'Telefonunuzda Bluetooth eşleştirme penceresi '
                          'açıldığında bu kodu girin. Kod, şasi numaranızın '
                          'son 6 hanesidir.',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 18,
          child: Text(
            '$number.',
            style: t.note.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: Text(text, style: t.note)),
      ],
    );
  }
}
