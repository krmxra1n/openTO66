/// Servis durumu: açık iş emirleri ve servis geçmişi (salt okunur).
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/service_cards.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'drive_format.dart';
import 'service_status_providers.dart';
import 'ui_utils.dart';

class ServiceStatusScreen extends ConsumerWidget {
  const ServiceStatusScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    return ScreenScaffold(
      title: 'Servis durumu',
      onRefresh: () => ref.refresh(serviceStatusProvider.future),
      children: [
        Text(
          'İş emirlerinin son durumu ve servis geçmişi.',
          style: t.bodySecondary,
        ),
        gap12,
        AsyncBody<ServiceCards>(
          value: ref.watch(serviceStatusProvider),
          onRetry: () => ref.invalidate(serviceStatusProvider),
          builder: (context, d) => _ServiceBody(data: d),
        ),
      ],
    );
  }
}

class _ServiceBody extends StatelessWidget {
  const _ServiceBody({required this.data});

  final ServiceCards data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d.isEmpty) {
      return const NoteCard(
        key: Key('service_empty'),
        icon: CupertinoIcons.wrench_fill,
        text: 'Bu araç için kayıtlı bir servis işlemi yok.',
      );
    }
    final active = d.records.where((r) => !r.isCompleted).toList();
    final history = d.records.where((r) => r.isCompleted).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassCard(
          key: const Key('service_summary'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Wrap(
            spacing: 28,
            runSpacing: 10,
            children: [
              _Metric(label: 'Açık işlem', value: '${active.length}'),
              _Metric(label: 'Tamamlanan', value: '${history.length}'),
              _Metric(label: 'Toplam kayıt', value: '${d.records.length}'),
            ],
          ),
        ),
        if (active.isNotEmpty) ...[
          const SectionLabel('Devam eden işlemler'),
          for (var i = 0; i < active.length; i++) ...[
            _ServiceCard(record: active[i], index: i),
            if (i < active.length - 1) gap12,
          ],
        ],
        if (history.isNotEmpty) ...[
          const SectionLabel('Servis geçmişi'),
          for (var i = 0; i < history.length; i++) ...[
            _ServiceCard(record: history[i], index: i),
            if (i < history.length - 1) gap12,
          ],
        ],
        if (d.lastUpdatedAt != null) ...[
          gap12,
          Text(
            'Son güncelleme: ${fmtTimeRange(d.lastUpdatedAt, null)}',
            style: context.tokens.statLabel,
          ),
        ],
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: t.rowTitle),
        const SizedBox(height: 2),
        Text(label, style: t.statLabel),
      ],
    );
  }
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.record, required this.index});

  final ServiceRecord record;
  final int index;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final r = record;
    final at = r.statusUpdatedAt;
    final done = r.completedOfferedReqCount;
    final total = r.totalOfferedReqCount;
    final hasProgress = total != null && total > 0 && done != null;
    final ratio = hasProgress ? (done / total).clamp(0.0, 1.0) : 0.0;
    final requests = r.offeredRequests
        .where((x) => x.description != null)
        .toList(growable: false);
    return GlassCard(
      key: ValueKey('service_record_${r.isCompleted ? 'done' : 'open'}_$index'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  at == null ? 'Servis kaydı' : fmtTimeRange(at, null),
                  style: t.rowSub,
                ),
              ),
              const SizedBox(width: 8),
              StatusChip(
                label: serviceStatusLabel(r.status),
                color: r.isCompleted ? t.green : t.blue,
              ),
            ],
          ),
          if (r.currentStatus != null &&
              r.currentStatus!.toUpperCase() != r.status?.toUpperCase()) ...[
            const SizedBox(height: 6),
            Text(
              'Akış: ${serviceStatusLabel(r.currentStatus)}',
              style: t.rowSub,
            ),
          ],
          if (hasProgress) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Text('İşlemler $done/$total', style: t.statLabel),
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 5,
                      backgroundColor: t.track,
                      color: r.isCompleted ? t.green : t.blue,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (requests.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final req in requests)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        req.completed
                            ? CupertinoIcons.checkmark_circle_fill
                            : CupertinoIcons.circle,
                        size: 13,
                        color: req.completed ? t.green : t.label3,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(child: Text(req.description!, style: t.rowSub)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
