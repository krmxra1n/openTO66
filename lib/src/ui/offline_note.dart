/// Ana ekranda "internet yok" satırı: neyin çalışmaya devam ettiğini söyler,
/// internet gelince kendiliğinden kaybolur.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/note_card.dart';
import 'offline_access.dart';
import 'ui_providers.dart';

class OfflineNote extends ConsumerStatefulWidget {
  const OfflineNote({super.key});

  /// Ekran açıkken bu aralıkla yeniden denenir.
  static const retryEvery = Duration(seconds: 20);

  @override
  ConsumerState<OfflineNote> createState() => _OfflineNoteState();
}

class _OfflineNoteState extends ConsumerState<OfflineNote> {
  late final Timer _retry;

  @override
  void initState() {
    super.initState();
    _retry = Timer.periodic(OfflineNote.retryEvery, (_) {
      final app = WidgetsBinding.instance.lifecycleState;
      if (app == null || app == AppLifecycleState.resumed) _reload();
    });
  }

  @override
  void dispose() {
    _retry.cancel();
    super.dispose();
  }

  void _reload() {
    if (ref.read(vehicleSummaryProvider).isLoading) return;
    ref.invalidate(vehicleSummaryProvider);
  }

  @override
  Widget build(BuildContext context) {
    final ready = ref.watch(offlineKeyReadyProvider).valueOrNull;
    return NoteCard(
      key: const Key('offline_note'),
      icon: CupertinoIcons.wifi_slash,
      text: switch (ready) {
        true =>
          'İnternet yok. Kilit ve bagajı aracınızın yanındayken kullanmaya '
              'devam edebilirsiniz.',
        false =>
          'İnternet yok. Anahtarın internetsiz çalışması için uygulamayı bir '
              'kez internete bağlıyken açın.',
        null => 'İnternet yok.',
      },
      actionLabel: 'Yenile',
      onAction: _reload,
    );
  }
}
