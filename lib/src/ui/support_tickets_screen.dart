/// Destek kayıtları: destek taleplerinin durumu ve geçmişi (salt okunur).
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/support_tickets.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'drive_format.dart';
import 'support_tickets_providers.dart';
import 'ui_utils.dart';

class SupportTicketsScreen extends ConsumerWidget {
  const SupportTicketsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    return ScreenScaffold(
      title: 'Destek kayıtları',
      onRefresh: () => ref.refresh(supportTicketsProvider.future),
      children: [
        Text(
          'Destek hattına ilettiğiniz taleplerin durumu ve geçmişi.',
          style: t.bodySecondary,
        ),
        gap12,
        AsyncBody<SupportTickets>(
          value: ref.watch(supportTicketsProvider),
          onRetry: () => ref.invalidate(supportTicketsProvider),
          builder: (context, d) => _TicketsBody(data: d),
        ),
      ],
    );
  }
}

class _TicketsBody extends StatelessWidget {
  const _TicketsBody({required this.data});

  final SupportTickets data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d.isEmpty) {
      return const NoteCard(
        key: Key('tickets_empty'),
        icon: CupertinoIcons.chat_bubble_2_fill,
        text: 'Henüz bir destek talebi oluşturmamışsın.',
      );
    }
    final active = d.records.where((x) => !x.isClosed).toList();
    final history = d.records.where((x) => x.isClosed).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassCard(
          key: const Key('tickets_summary'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Wrap(
            spacing: 28,
            runSpacing: 10,
            children: [
              _Metric(label: 'Açık talep', value: '${active.length}'),
              _Metric(label: 'Geçmiş talep', value: '${history.length}'),
            ],
          ),
        ),
        if (active.isNotEmpty) ...[
          const SectionLabel('Açık talepler'),
          for (var i = 0; i < active.length; i++) ...[
            _TicketCard(ticket: active[i], index: i),
            if (i < active.length - 1) gap12,
          ],
        ],
        if (history.isNotEmpty) ...[
          const SectionLabel('Geçmiş talepler'),
          for (var i = 0; i < history.length; i++) ...[
            _TicketCard(ticket: history[i], index: i),
            if (i < history.length - 1) gap12,
          ],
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

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket, required this.index});

  final SupportTicket ticket;
  final int index;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final x = ticket;
    final category = [
      x.categoryName,
      x.subCategoryName,
    ].whereType<String>().where((s) => s.isNotEmpty).toSet().join(' · ');
    return GlassCard(
      key: ValueKey('ticket_${x.isClosed ? 'history' : 'active'}_$index'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(x.typeName ?? 'Destek talebi', style: t.rowTitle),
              ),
              const SizedBox(width: 8),
              StatusChip(
                label: x.statusLabel,
                color: x.isClosed ? t.label2 : t.blue,
              ),
            ],
          ),
          if (category.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(category, style: t.rowSub),
          ],
          if (x.description != null) ...[
            const SizedBox(height: 8),
            Text(x.description!, style: t.bodySecondary),
          ],
          if (x.createdAt != null) ...[
            const SizedBox(height: 8),
            Text(
              '${fmtDayMonthYear(x.createdAt!)}'
              '${x.closedAt == null ? '' : ' – ${fmtDayMonthYear(x.closedAt!)}'}',
              style: t.statLabel,
            ),
          ],
        ],
      ),
    );
  }
}
