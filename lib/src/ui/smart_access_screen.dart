/// Dijital anahtar: araca tek dokunuşla bağlanma ve araç komutları.
///
/// KURALLAR:
///  * Komutlar yalnızca bağlantı hazırken çalışır; aynı anda tek komut gider ve
///    hiçbir komut otomatik tekrarlanmaz.
///  * "Çalıştır" yanlışlıkla tetiklenmesin diye basılı tutularak çalışır.
///  * Durdurma komutu yoktur.
///  * Eşleştirme gerekiyorsa kod (şasi no son 6 hane) bu ekranda gösterilir.
///  * Araç görseli yalnızca aracın onayladığı komuttan sonra hareket eder.
library;

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/app_config.dart';
import '../theme/app_theme.dart';
import '../widgets/car_stage.dart';
import '../widgets/glass_card.dart';
import '../widgets/grouped_list.dart';
import '../widgets/hold_bar.dart';
import '../widgets/note_card.dart';
import '../widgets/pairing_code_card.dart';
import '../widgets/primary_button.dart';
import 'appearance/appearance_providers.dart';
import 'car_pose.dart';
import 'drive_format.dart';
import 'key_setup.dart';
import 'offline_access.dart';
import 'quick_command.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';
import 'vehicle_link.dart';

/// Gösterilecek komutlar. Durdurma bilinçli olarak YOK.
class _Command {
  const _Command(this.code, this.label, this.icon);

  final int code;
  final String label;
  final IconData icon;

  /// Kart içindeki kısa etiket.
  String get short => switch (code) {
    CarCommand.doorClose => 'Kilitle',
    CarCommand.etgClose => 'Kapat',
    _ => 'Aç',
  };
}

const _commands = [
  _Command(CarCommand.doorOpen, 'Kilidi aç', CupertinoIcons.lock_open_fill),
  _Command(CarCommand.doorClose, 'Kilitle', CupertinoIcons.lock_fill),
  _Command(CarCommand.etgOpen, 'Bagajı aç', CupertinoIcons.arrow_up_to_line),
  _Command(
    CarCommand.etgClose,
    'Bagajı kapat',
    CupertinoIcons.arrow_down_to_line,
  ),
  _Command(CarCommand.carStart, 'Çalıştır', CupertinoIcons.power),
];

String _seconds(Duration d) =>
    '${fmtNum(d.inMilliseconds / 1000, digits: 1)} sn';

class SmartAccessScreen extends ConsumerStatefulWidget {
  const SmartAccessScreen({super.key});

  @override
  ConsumerState<SmartAccessScreen> createState() => _SmartAccessScreenState();
}

class _SmartAccessScreenState extends ConsumerState<SmartAccessScreen> {
  bool _renewing = false;

  /// Anahtar kendiliğinden yenilenir; isteyen hemen de yenileyebilir.
  Future<void> _renewKey() async {
    final vin = ref.read(selectedVehicleProvider)?.vin;
    final accountId = ref.read(accountIdProvider);
    if (_renewing || vin == null || accountId == null) return;
    setState(() => _renewing = true);
    final renewed = await ref
        .read(appCertificateSourceProvider)
        .renewNow(vin: vin, accountId: accountId);
    if (!mounted) return;
    setState(() => _renewing = false);
    ref.invalidate(keyDatesProvider);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            renewed
                ? 'Anahtar yenilendi. Araca bir kez bağlanın; sorun olursa '
                      'kendiliğinden eskisine döner.'
                : 'Şu an yenilenemedi. Mevcut anahtarınız çalışmaya devam '
                      'ediyor.',
          ),
        ),
      );
  }

  void _connect() {
    ref.read(quickCommandProvider.notifier).clearError();
    ref.read(vehicleLinkProvider.notifier).connect();
  }

  void _send(_Command c) {
    HapticFeedback.mediumImpact();
    ref.read(quickCommandProvider.notifier).send(c.code);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final link = ref.watch(vehicleLinkProvider);
    final pose = ref.watch(carPoseProvider);
    final quick = ref.watch(quickCommandProvider);
    final running = quick.busy ? quick.command : null;
    final code = pairingCodeOf(ref.watch(selectedVehicleProvider)?.vin);
    final needsSetup =
        !link.connected &&
        !link.busy &&
        (link.needsSetup ||
            ref.watch(digitalKeyReadyProvider).valueOrNull == false);

    final (String status, Color dot) = switch (link.phase) {
      VehicleLinkPhase.connected => ('Bağlı', t.green),
      VehicleLinkPhase.searching => ('Araç aranıyor…', t.orange),
      VehicleLinkPhase.pairing => ('Eşleştirme bekleniyor', t.orange),
      VehicleLinkPhase.connecting => ('Bağlanıyor…', t.orange),
      VehicleLinkPhase.failed => ('Bağlı değil', t.red),
      VehicleLinkPhase.idle => ('Bağlı değil', t.label3),
    };

    return ScreenScaffold(
      title: 'Dijital anahtar',
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ref.watch(carModelProvider).displayName, style: t.h3),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: dot,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          status,
                          key: const Key('link_status'),
                          style: t.rowSub.copyWith(fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        CarStage(
          model: ref.watch(carModelProvider),
          color: ref.watch(carColorProvider),
          pose: pose,
        ),
        gap12,
        if (link.connected)
          _commandPanel(t, pose, running)
        else if (needsSetup)
          _setupCard(context, t)
        else
          _connectCard(t, link),
        if (link.phase == VehicleLinkPhase.pairing && code != null) ...[
          gap12,
          PairingCodeCard(code: code, active: true),
        ],
        if (quick.error ?? (needsSetup ? null : link.error)
            case final error?) ...[
          gap12,
          NoteCard(
            key: const Key('link_error'),
            icon: CupertinoIcons.exclamationmark_circle_fill,
            iconColor: t.red,
            text: error,
          ),
        ],
        const SectionLabel('Bu telefon'),
        GroupedList(
          children: [
            ListRow(
              key: const Key('row_digital_key'),
              icon: CupertinoIcons.lock_shield_fill,
              iconColor: RowIconColors.key,
              title: 'Dijital anahtar kurulumu',
              subtitle: 'Anahtar ve Bluetooth eşleştirme',
              chevron: true,
              onTap: () => context.push('/vehicle/digital-key'),
            ),
            if (ref.watch(keyDatesProvider).valueOrNull case final dates?)
              ListRow(
                key: const Key('row_key_dates'),
                icon: CupertinoIcons.arrow_2_circlepath,
                iconColor: RowIconColors.key,
                title: 'Anahtar geçerliliği',
                subtitle:
                    '${fmtDayMonthYear(dates.expiresAt.toLocal())} · '
                    'kendiliğinden yenilenir',
                value: _renewing ? 'Yenileniyor…' : 'Yenile',
                onTap: _renewing ? null : _renewKey,
              ),
            if (ref.watch(lastLinkTimeProvider) case final time?)
              ListRow(
                key: const Key('row_link_time'),
                icon: CupertinoIcons.timer,
                iconColor: RowIconColors.key,
                title: 'Son bağlantı',
                subtitle:
                    'Araca ulaşma ${_seconds(time.reach)} · '
                    'doğrulama ${_seconds(time.verify)}',
                value: _seconds(time.total),
              ),
            if (link.connected)
              ListRow(
                key: const Key('ble_disconnect_button'),
                icon: CupertinoIcons.bluetooth,
                iconColor: RowIconColors.neutral,
                title: 'Bağlantıyı kes',
                titleColor: t.red,
                onTap: running != null
                    ? null
                    : ref.read(vehicleLinkProvider.notifier).disconnect,
              ),
          ],
        ),
      ],
    );
  }

  Widget _connectCard(AppTokens t, VehicleLinkState link) => GlassCard(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          switch (link.phase) {
            VehicleLinkPhase.searching => 'Aracınız aranıyor',
            VehicleLinkPhase.pairing => 'Eşleştirme kodunu girin',
            VehicleLinkPhase.connecting => 'Güvenli bağlantı kuruluyor',
            _ => 'Aracınıza bağlanın',
          },
          textAlign: TextAlign.center,
          style: t.rowTitle,
        ),
        const SizedBox(height: 4),
        Text(
          'Aracınızın yakınında olun ve Bluetooth’u açık tutun.',
          textAlign: TextAlign.center,
          style: t.rowSub,
        ),
        const SizedBox(height: 14),
        PrimaryButton(
          key: const Key('ble_connect_button'),
          label: link.busy
              ? 'Bağlanıyor'
              : link.phase == VehicleLinkPhase.failed
              ? 'Yeniden dene'
              : 'Bağlan',
          icon: CupertinoIcons.bluetooth,
          loading: link.busy,
          onPressed: link.busy ? null : _connect,
        ),
        if (link.phase == VehicleLinkPhase.pairing) ...[
          const SizedBox(height: 10),
          Center(
            child: PillButton(
              key: const Key('link_cancel'),
              label: 'Vazgeç',
              filled: false,
              onPressed: ref.read(vehicleLinkProvider.notifier).disconnect,
            ),
          ),
        ],
      ],
    ),
  );

  Widget _setupCard(BuildContext context, AppTokens t) => GlassCard(
    key: const Key('setup_card'),
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Dijital anahtarınızı kurun',
          textAlign: TextAlign.center,
          style: t.rowTitle,
        ),
        const SizedBox(height: 4),
        Text(
          'Bu telefonda henüz dijital anahtar yok. Kurulum tek adımla '
          'başlar.',
          textAlign: TextAlign.center,
          style: t.rowSub,
        ),
        const SizedBox(height: 14),
        PrimaryButton(
          key: const Key('go_setup_button'),
          label: 'Anahtarı kur',
          icon: CupertinoIcons.lock_shield_fill,
          onPressed: () => context.push('/vehicle/digital-key'),
        ),
      ],
    ),
  );

  _Command _cmd(int code) => _commands.firstWhere((c) => c.code == code);

  Widget _commandPanel(AppTokens t, CarPose pose, int? running) => Column(
    key: const Key('command_panel'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _ActionCard(
                title: 'Kapılar',
                status: switch (pose.locked) {
                  true => 'Kilitli',
                  false => 'Kilit açık',
                  null => 'Hazır',
                },
                actions: [
                  (_cmd(CarCommand.doorOpen), pose.locked == false),
                  (_cmd(CarCommand.doorClose), pose.locked == true),
                ],
                running: running,
                onSend: _send,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ActionCard(
                title: 'Bagaj',
                status: pose.trunkOpen ? 'Açık' : 'Hazır',
                actions: [
                  (_cmd(CarCommand.etgOpen), pose.trunkOpen),
                  (_cmd(CarCommand.etgClose), false),
                ],
                running: running,
                onSend: _send,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      HoldBar(
        key: const Key('ble_cmd_${CarCommand.carStart}'),
        running: running == CarCommand.carStart,
        started: pose.started,
        onHeld: running == null ? () => _send(_cmd(CarCommand.carStart)) : null,
      ),
    ],
  );
}

/// İki eylemli kart; geçerli durumun düğmesi vurgulanır.
class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.title,
    required this.status,
    required this.actions,
    required this.running,
    required this.onSend,
  });

  final String title;
  final String status;
  final List<(_Command, bool)> actions;
  final int? running;
  final void Function(_Command) onSend;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.rowTitle),
          const SizedBox(height: 1),
          Text(status, style: t.rowSub),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final (i, (c, active)) in actions.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _ActionButton(
                    key: Key('ble_cmd_${c.code}'),
                    command: c,
                    active: active,
                    busy: running == c.code,
                    onTap: running == null ? () => onSend(c) : null,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatefulWidget {
  const _ActionButton({
    super.key,
    required this.command,
    required this.active,
    required this.busy,
    required this.onTap,
  });

  final _Command command;
  final bool active;
  final bool busy;
  final VoidCallback? onTap;

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final w = widget;
    final fg = w.active ? Colors.white : t.label;
    return Semantics(
      button: true,
      enabled: w.onTap != null,
      selected: w.active,
      label: w.command.label,
      onTap: w.onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: w.onTap == null ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: w.onTap,
        child: AnimatedScale(
          scale: _down ? .95 : 1,
          duration: const Duration(milliseconds: 110),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            height: 74,
            decoration: BoxDecoration(
              color: w.active ? t.blue : t.fill,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  height: 24,
                  child: w.busy
                      ? CupertinoActivityIndicator(radius: 10, color: fg)
                      : Icon(w.command.icon, size: 21, color: fg),
                ),
                const SizedBox(height: 6),
                Text(
                  w.command.short,
                  maxLines: 1,
                  style: t.cmdLabel.copyWith(color: fg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
