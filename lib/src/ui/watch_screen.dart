/// Akıllı saat: bağlantı, anahtar paylaşımı ve saatteki anahtarın geçerliliği.
///
/// Oturum, sertifika ve anahtar değerleri bu ekrana hiç gelmez; anahtarın
/// yalnızca tarihleri gösterilir.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charging_providers.dart' show clockProvider;
import '../offline/offline_vault.dart' show WatchKeyRecord;
import '../theme/app_theme.dart';
import '../watch/watch_models.dart';
import '../watch/watch_providers.dart';
import '../widgets/glass_card.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'drive_format.dart' show fmtDayMonthYear;
import 'ui_utils.dart';
import 'watch_sync.dart';

class WatchScreen extends ConsumerStatefulWidget {
  const WatchScreen({super.key});

  @override
  ConsumerState<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends ConsumerState<WatchScreen> {
  late final AppLifecycleListener _lifecycle;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(ref.read(watchSyncProvider).refresh()),
    );
    Future<void>.microtask(() {
      if (mounted) unawaited(ref.read(watchSyncProvider).start());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await ref.read(watchSyncProvider).refresh();
    if (mounted) setState(() => _refreshing = false);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(watchStateProvider, (previous, next) {
      final text = next.notice;
      if (text == null || previous?.noticeId == next.noticeId) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    });
    final s = ref.watch(watchStateProvider);
    final share = _ShareView.of(s);
    final busy = _refreshing || s.busy;

    return ScreenScaffold(
      title: 'Akıllı saat',
      onRefresh: _refresh,
      children: [
        const SizedBox(height: 6),
        if (!s.initialized)
          const _LoadingCard()
        else
          _StatusCard(
            key: const Key('watch_connection'),
            view: _connection(context, s.capabilities),
          ),
        if (s.initialized && share != null) ...[
          const SizedBox(height: 12),
          _StatusCard(
            key: const Key('watch_share'),
            view: share.resolve(context, s.notice),
          ),
        ],
        if (s.initialized && s.key != null)
          _KeyDetails(record: s.key!, now: ref.watch(clockProvider)())
        else ...[
          const SizedBox(height: 12),
          const NoteCard(
            key: Key('watch_info'),
            icon: CupertinoIcons.info_circle_fill,
            title: 'Saatte openTO66 Saat uygulaması gerekir',
            text:
                'Saatiniz araç verilerini ve kendi güvenli anahtarını saat '
                'uygulaması üzerinden alır. Anahtar paylaşılırken iki '
                'uygulamayı da açık tutun.',
          ),
        ],
        const SizedBox(height: 18),
        PrimaryButton(
          key: const Key('watch_refresh'),
          label: 'Yenile',
          icon: CupertinoIcons.arrow_clockwise,
          loading: busy,
          onPressed: busy ? null : _refresh,
        ),
      ],
    );
  }

  static _StatusView _connection(BuildContext context, WatchCapabilities c) {
    final t = context.tokens;
    if (!c.supported) {
      return const _StatusView(
        icon: Icons.watch_off_rounded,
        color: RowIconColors.neutral,
        title: 'Bu cihaz akıllı saat bağlantısını desteklemiyor.',
      );
    }
    if (!c.paired) {
      return const _StatusView(
        icon: Icons.watch_off_rounded,
        color: RowIconColors.neutral,
        title: 'Eşleşmiş saat yok',
        detail:
            'Önce saatinizi telefonunuzla eşleştirin, sonra Yenile\'ye '
            'dokunun.',
      );
    }
    if (!c.reachable) {
      return _StatusView(
        icon: Icons.watch_rounded,
        color: t.orange,
        title: 'Saat uygulamasına şu an ulaşılamıyor',
        detail: 'Saatinizi yakınınıza alın ve saatteki uygulamayı açın.',
      );
    }
    return _StatusView(
      icon: Icons.watch_rounded,
      color: t.green,
      title: 'Saat bağlı',
      detail: 'Telefonunuz saatinize ulaşabiliyor.',
    );
  }
}

/// Anahtar paylaşımı satırı; gösterecek bir şey yoksa [of] null döner.
enum _ShareView {
  awaiting,
  creating,
  sharing,
  shared,
  failed;

  static _ShareView? of(WatchState s) {
    if (!s.capabilities.canUpdateContext) return null;
    return switch (s.sharePhase) {
      WatchSharePhase.idle => null,
      // Saate ulaşılamıyorken veya saatin anahtarı zaten varken "bekleniyor"
      // demek yanıltıcı olurdu.
      WatchSharePhase.awaitingWatchKey =>
        s.capabilities.reachable && s.key == null ? awaiting : null,
      WatchSharePhase.creatingCertificate => creating,
      WatchSharePhase.sharingCertificate => sharing,
      WatchSharePhase.shared => shared,
      WatchSharePhase.failed => failed,
    };
  }

  _StatusView resolve(BuildContext context, String? reason) {
    final t = context.tokens;
    return switch (this) {
      awaiting => const _StatusView(
        icon: CupertinoIcons.lock_shield_fill,
        color: RowIconColors.neutral,
        title: 'Saatten anahtar bekleniyor…',
        detail: 'Paylaşımı saat uygulaması başlatır.',
      ),
      creating => const _StatusView(
        icon: CupertinoIcons.lock_shield_fill,
        color: RowIconColors.key,
        title: 'Sertifika hazırlanıyor…',
        progress: true,
      ),
      sharing => const _StatusView(
        icon: CupertinoIcons.lock_shield_fill,
        color: RowIconColors.key,
        title: 'Sertifika saate gönderiliyor…',
        progress: true,
      ),
      shared => _StatusView(
        icon: CupertinoIcons.checkmark_shield_fill,
        color: t.green,
        title: 'Saatle güvenli anahtar paylaşıldı.',
      ),
      failed => _StatusView(
        icon: CupertinoIcons.exclamationmark_shield_fill,
        color: t.red,
        title: 'Saat sertifikası paylaşılamadı. Yeniden deneyin.',
        detail: [
          ?reason,
          'Paylaşımı saat uygulamasından yeniden başlatın.',
        ].join('\n'),
      ),
    };
  }
}

class _KeyDetails extends StatelessWidget {
  const _KeyDetails({required this.record, required this.now});

  final WatchKeyRecord record;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dates = record.dates;
    final expired = dates.isExpired(now);
    final renewing = dates.needsRenewal(now);
    return Column(
      key: const Key('watch_key'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Saatteki anahtar'),
        GroupedList(
          inset: 14,
          children: [
            ListRow(
              icon: expired
                  ? CupertinoIcons.exclamationmark_shield_fill
                  : CupertinoIcons.checkmark_shield_fill,
              iconColor: expired ? t.red : t.green,
              title: expired ? 'Süresi dolmuş' : 'Geçerli',
              subtitle: expired
                  ? 'Saat uygulamasını telefonun yanında açın; yenisini '
                        'kendisi ister'
                  : 'Saatiniz araca bu anahtarla kendisi bağlanır',
              value: expired
                  ? null
                  : '${dates.expiresAt.difference(now).inDays} gün',
            ),
            ListRow(
              title: 'Başlangıç',
              value: fmtDayMonthYear(dates.issuedAt.toLocal()),
            ),
            ListRow(
              title: 'Bitiş',
              value: fmtDayMonthYear(dates.expiresAt.toLocal()),
            ),
            if (!expired)
              ListRow(
                title: 'Yenileme',
                subtitle: renewing
                    ? 'Saat uygulamasını telefonun yanında açın'
                    : 'Kendiliğinden, saat telefonun yanındayken',
                value: renewing
                    ? 'Zamanı geldi'
                    : fmtDayMonthYear(dates.renewsAt.toLocal()),
              ),
            if (record.seenAt case final seenAt?)
              ListRow(
                title: 'Saatten son haber',
                value: fmtAgo(seenAt, now: now),
              ),
          ],
        ),
      ],
    );
  }
}

@immutable
class _StatusView {
  const _StatusView({
    required this.icon,
    required this.color,
    required this.title,
    this.detail,
    this.progress = false,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? detail;
  final bool progress;
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({super.key, required this.view});

  final _StatusView view;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final detail = view.detail;
    // Durum değişince ekran okuyucu yeni metni tek parça okur.
    return MergeSemantics(
      child: Semantics(
        liveRegion: true,
        child: GlassCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              RowIconBox(icon: view.icon, color: view.color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(view.title, style: t.rowTitle),
                    if (detail != null) ...[
                      const SizedBox(height: 2),
                      Text(detail, style: t.rowSub.copyWith(height: 1.4)),
                    ],
                  ],
                ),
              ),
              if (view.progress) ...[
                const SizedBox(width: 10),
                const CupertinoActivityIndicator(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) => GlassCard(
    key: const Key('watch_loading'),
    padding: const EdgeInsets.all(18),
    child: Row(
      children: [
        const CupertinoActivityIndicator(),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Saat durumu okunuyor…',
            style: context.tokens.bodySecondary,
          ),
        ),
      ],
    ),
  );
}
