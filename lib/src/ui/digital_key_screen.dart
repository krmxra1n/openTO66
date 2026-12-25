/// Dijital anahtar kurulumu: tek birincil düğme, kendi ilerleyen adımlar.
///
/// Akış `key_setup.dart` içindedir. Eşleştirme kodu (şasi numarasının son 6
/// hanesi) kurulum boyunca görünür ve eşleştirme adımı atlanamaz.
library;

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../widgets/car_stage.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/pairing_code_card.dart';
import '../widgets/primary_button.dart';
import 'appearance/appearance_providers.dart';
import 'car_pose.dart';
import 'key_setup.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';
import 'vehicle_link.dart';

class DigitalKeyScreen extends ConsumerWidget {
  const DigitalKeyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final code = pairingCodeOf(ref.watch(selectedVehicleProvider)?.vin);
    if (ref.watch(accountIdProvider) == null || code == null) {
      return const ScreenScaffold(
        title: 'Dijital anahtar kurulumu',
        children: [
          SizedBox(height: 12),
          NoteCard(
            text:
                'Kurulum için oturumunuzun açık ve bir aracın seçili olması '
                'gerekir. Araç listesine dönüp aracınızı seçin.',
          ),
        ],
      );
    }
    return _SetupBody(code: code);
  }
}

class _SetupBody extends ConsumerWidget {
  const _SetupBody({required this.code});

  final String code;

  static const _titles = {
    KeySetupStage.prepare: 'Güvenli anahtar',
    KeySetupStage.register: 'Araca tanımlama',
    KeySetupStage.pair: 'Bluetooth eşleştirme',
    KeySetupStage.connect: 'Güvenli bağlantı',
  };

  static const _hints = {
    KeySetupStage.prepare: 'Anahtarınız bu telefonda güvenle oluşturulur',
    KeySetupStage.register: 'Anahtar, aracınız için etkinleştirilir',
    KeySetupStage.pair: 'Telefonunuzdaki pencereye 6 haneli kodu girersiniz',
    KeySetupStage.connect: 'Telefon ve araç birbirini doğrular',
  };

  static const _active = {
    KeySetupStage.prepare: 'Hazırlanıyor…',
    KeySetupStage.register: 'Araca tanımlanıyor…',
    KeySetupStage.pair: 'Araç aranıyor…',
    KeySetupStage.connect: 'Bağlantı kuruluyor…',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final s = ref.watch(keySetupProvider);
    final waitingCode =
        s.running &&
        ref.watch(vehicleLinkProvider.select((l) => l.phase)) ==
            VehicleLinkPhase.pairing;
    final setup = ref.read(keySetupProvider.notifier);

    return ScreenScaffold(
      title: 'Dijital anahtar kurulumu',
      bottom: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
          child: PrimaryButton(
            key: const Key('setup_primary'),
            label: s.finished
                ? 'Tamam'
                : s.running
                ? (waitingCode ? 'Kod bekleniyor' : 'Kuruluyor')
                : s.error != null
                ? 'Yeniden dene'
                : s.started
                ? 'Kuruluma devam et'
                : 'Kurulumu başlat',
            loading: s.running,
            onPressed: s.running
                ? null
                : s.finished
                ? () => Navigator.of(context).maybePop()
                : setup.run,
          ),
        ),
      ),
      children: [
        CarStage(
          model: ref.watch(carModelProvider),
          color: ref.watch(carColorProvider),
          height: 180,
          pose: ref.watch(carPoseProvider),
        ),
        const SizedBox(height: 10),
        Text(
          s.finished ? 'Anahtarınız hazır' : 'Telefonunuz anahtarınız olsun',
          textAlign: TextAlign.center,
          style: t.h3,
        ),
        const SizedBox(height: 4),
        Text(
          s.finished
              ? 'Aracınızı artık bu telefonla kilitleyip açabilirsiniz.'
              : 'Aracınızın yanında olun. Kurulum, aracınızın dijital '
                    'anahtarını bu telefona tanımlar.',
          textAlign: TextAlign.center,
          style: t.bodySecondary,
        ),
        gap16,
        PairingCodeCard(
          code: code,
          active: waitingCode,
          done: s.done.contains(KeySetupStage.pair),
        ),
        gap12,
        GroupedList(
          children: [
            for (final stage in KeySetupStage.values)
              _stageRow(t, s, stage, waitingCode),
          ],
        ),
        if (s.error != null) ...[
          gap12,
          NoteCard(
            key: const Key('setup_error'),
            icon: CupertinoIcons.exclamationmark_circle_fill,
            iconColor: t.red,
            title: 'Kurulum tamamlanamadı',
            text: '${s.error} Tamamlanan adımlar korunur.',
          ),
        ],
        if (waitingCode) ...[
          gap12,
          Center(
            child: PillButton(
              key: const Key('setup_cancel'),
              label: 'Şimdi değil',
              filled: false,
              onPressed: setup.cancelPairing,
            ),
          ),
        ],
      ],
    );
  }

  Widget _stageRow(
    AppTokens t,
    KeySetupState s,
    KeySetupStage stage,
    bool waitingCode,
  ) {
    final done = s.done.contains(stage);
    final current = s.stage == stage && !done;
    final running = s.running && current;
    final failed = s.error != null && current;
    final (IconData icon, Color color) = done
        ? (CupertinoIcons.checkmark_alt, t.green)
        : failed
        ? (CupertinoIcons.exclamationmark, t.red)
        : switch (stage) {
            KeySetupStage.prepare => (
              CupertinoIcons.lock_shield_fill,
              running ? t.blue : RowIconColors.neutral,
            ),
            KeySetupStage.register => (
              CupertinoIcons.car_detailed,
              running ? t.blue : RowIconColors.neutral,
            ),
            KeySetupStage.pair => (
              CupertinoIcons.bluetooth,
              running ? t.blue : RowIconColors.neutral,
            ),
            KeySetupStage.connect => (
              CupertinoIcons.antenna_radiowaves_left_right,
              running ? t.blue : RowIconColors.neutral,
            ),
          };
    return ListRow(
      key: Key('setup_stage_${stage.name}'),
      icon: icon,
      iconColor: color,
      title: _titles[stage]!,
      subtitle: done
          ? 'Tamamlandı'
          : running
          ? (stage == KeySetupStage.pair && waitingCode
                ? 'Telefonunuzdaki pencereye kodu girin'
                : _active[stage])
          : _hints[stage],
      trailing: running ? const CupertinoActivityIndicator(radius: 9) : null,
    );
  }
}
