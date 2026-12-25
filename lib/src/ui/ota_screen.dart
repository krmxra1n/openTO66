/// OTA durumu — SALT OKUNUR. Kurulum başlatma YOKTUR.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../theme/app_theme.dart';
import '../widgets/grouped_list.dart';
import '../widgets/nav_bar.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'ui_utils.dart';

class OtaScreen extends ConsumerWidget {
  const OtaScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ota = ref.watch(otaStatusProvider);
    return ScreenScaffold(
      title: 'Yazılım güncellemesi',
      navTrailing: RefreshNavButton(
        onPressed: () => ref.invalidate(otaStatusProvider),
      ),
      onRefresh: () async {
        ref.invalidate(otaStatusProvider);
        try {
          await ref.read(otaStatusProvider.future);
        } catch (_) {}
      },
      children: [
        AsyncBody<OtaStatus>(
          value: ota,
          onRetry: () => ref.invalidate(otaStatusProvider),
          builder: (context, s) => _OtaBody(status: s),
        ),
      ],
    );
  }
}

class _OtaBody extends StatelessWidget {
  const _OtaBody({required this.status});

  final OtaStatus status;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Özet', padding: EdgeInsets.fromLTRB(4, 8, 4, 8)),
        GroupedList(
          inset: 14,
          children: [
            ListRow(title: 'Yanıt', value: status.ok ? 'Alındı' : 'Boş / yok'),
            ListRow(title: 'Araç sayısı', value: '${status.vehicleCount}'),
            ListRow(
              title: 'Bekleyen güncelleme',
              value: '${status.totalUpdates}',
              trailing: status.totalUpdates > 0
                  ? Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: t.orange,
                        shape: BoxShape.circle,
                      ),
                    )
                  : null,
            ),
          ],
        ),
        for (var i = 0; i < status.vehicles.length; i++) ...[
          SectionLabel('Araç ${i + 1}'),
          GroupedList(
            inset: 14,
            children: [
              ListRow(
                title: 'Güncelleme sayısı (updateCount)',
                value: '${status.vehicles[i].updateCount}',
              ),
              ListRow(
                title: 'Servis gerekli',
                value: fmtBool(status.vehicles[i].serviceRequired),
                trailing: status.vehicles[i].serviceRequired
                    ? const StatusChip(label: 'Servis', warn: true)
                    : null,
              ),
              ListRow(
                title: 'Güncelleme bekleyen ECU (ecusNeedUpdate)',
                value: '${status.vehicles[i].ecusNeedUpdate.length}',
              ),
              for (final (n, ecu) in status.vehicles[i].ecusNeedUpdate.indexed)
                ListRow(
                  title: 'ECU ${n + 1}',
                  subtitle: _ecuLine(ecu),
                  subtitleMaxLines: null,
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        const NoteCard(
          icon: CupertinoIcons.eye_fill,
          iconColor: null,
          text:
              'Bu ekran yalnızca OTA durumunu GÖSTERİR. Güncelleme '
              'kurulumunu başlatma özelliği bu uygulamada yoktur; kurulum '
              'için aracın kendi ekranını / resmi uygulamayı kullanın.',
        ),
      ],
    );
  }

  /// ECU kaydından yalnızca basit (skaler) alanları, kısaltarak gösterir.
  static String _ecuLine(Map<String, dynamic> ecu) {
    final parts = <String>[];
    ecu.forEach((k, v) {
      if (v is String || v is num || v is bool) {
        final text = v.toString();
        parts.add(
          '$k: ${text.length > 40 ? '${text.substring(0, 40)}…' : text}',
        );
      }
    });
    return parts.isEmpty ? '• (ayrıntı yok)' : '• ${parts.take(4).join(' · ')}';
  }
}
