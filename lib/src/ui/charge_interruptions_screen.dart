/// Şarj kesintileri alt sayfası: aktif oturum sırasında aracın bildirdiği kısa
/// STANDBY/ERROR kesintileri (saat aralığı, süre, mod etiketi).
///
/// Kısa kesinti NORMALDİR; bu sayfa yalnızca bilgidir. Salt okunur.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/material.dart';

import '../charging/charge_format.dart';
import '../charging/charge_models.dart';
import '../theme/app_theme.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'ui_utils.dart';

/// "3 kesinti · toplam 9 dk" veya "Kesintisiz".
String interruptionSummary(List<ChargeInterruption> list) {
  if (list.isEmpty) return 'Kesintisiz';
  final total = list.fold(Duration.zero, (a, i) => a + i.duration);
  return '${list.length} kesinti · toplam ${fmtDuration(total)}';
}

/// Alt sayfayı açar.
Future<void> openChargeInterruptions(
  BuildContext context, {
  required List<ChargeInterruption> interruptions,
  String? subtitle,
}) {
  return Navigator.of(context).push<void>(
    CupertinoPageRoute<void>(
      builder: (_) => ChargeInterruptionsScreen(
        interruptions: interruptions,
        subtitle: subtitle,
      ),
    ),
  );
}

class ChargeInterruptionsScreen extends StatelessWidget {
  const ChargeInterruptionsScreen({
    super.key,
    required this.interruptions,
    this.subtitle,
  });

  final List<ChargeInterruption> interruptions;

  /// Başlık altı açıklama (örn. oturum tarihi).
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return ScreenScaffold(
      title: 'Kesintiler',
      children: [
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
            child: Text(subtitle!, style: context.tokens.bodySecondary),
          ),
        const SizedBox(height: 8),
        if (interruptions.isEmpty)
          const NoteCard(
            key: Key('interruptions_empty'),
            icon: CupertinoIcons.checkmark_circle_fill,
            text: 'Bu oturumda kesinti olmadı.',
          )
        else
          KeyedSubtree(
            key: const Key('interruptions_list'),
            child: GroupedList(
              inset: 14,
              children: [
                for (final i in interruptions)
                  ListRow(
                    title: '${fmtClock(i.start)} – ${fmtClock(i.end)}',
                    value: fmtDuration(i.duration),
                    trailing: StatusChip(label: i.label, warn: i.isError),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        const NoteCard(
          key: Key('interruptions_note'),
          text: 'Bu liste servise göstermek için kullanılabilir.',
        ),
      ],
    );
  }
}
