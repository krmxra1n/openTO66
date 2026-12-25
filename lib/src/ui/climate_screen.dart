/// Uzaktan iklim: durum, aç/kapat ve hedef sıcaklık komutu.
///
/// Durum ve komut mantığı ana ekranla ortaktır (bkz. climate_control.dart).
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/models.dart';
import '../core/app_config.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_circle_button.dart';
import '../widgets/nav_bar.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import '../widgets/status_chip.dart';
import '../widgets/temp_dial.dart';
import 'climate_control.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

class ClimateScreen extends ConsumerWidget {
  const ClimateScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final statusAsync = ref.watch(climateStatusProvider);
    final status = statusAsync.valueOrNull;
    final summary = ref.watch(vehicleSummaryProvider).valueOrNull;
    final c = ref.watch(climateControlProvider);
    final ctrl = ref.read(climateControlProvider.notifier);

    Widget chip;
    if (statusAsync.isLoading && status == null) {
      chip = const StatusChip(
        label: 'Durum alınıyor…',
        icon: CupertinoIcons.wind,
      );
    } else if (status == null || !status.available) {
      chip = const StatusChip(
        label: 'Durum alınamadı',
        icon: CupertinoIcons.exclamationmark_triangle_fill,
        warn: true,
      );
    } else if (c.pending || c.sending) {
      chip = StatusChip(
        label: c.label,
        icon: CupertinoIcons.wind,
        color: RowIconColors.climate,
      );
    } else if (status.activate == null) {
      chip = const StatusChip(
        label: 'Durum bilinmiyor',
        icon: CupertinoIcons.wind,
      );
    } else if (status.activate!) {
      chip = const StatusChip(label: 'Klima açık', icon: CupertinoIcons.wind);
    } else {
      chip = const StatusChip(
        label: 'Klima kapalı',
        icon: CupertinoIcons.thermometer_snowflake,
      );
    }

    return ScreenScaffold(
      title: 'Uzaktan iklim',
      navTrailing: RefreshNavButton(
        onPressed: () => ref.invalidate(climateStatusProvider),
      ),
      bottom: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          8,
          18,
          12 + MediaQuery.paddingOf(context).bottom,
        ),
        child: PrimaryButton(
          key: const Key('climate_send_button'),
          label: c.on ? 'Klimayı kapat' : 'Klimayı aç',
          icon: c.on ? CupertinoIcons.power : CupertinoIcons.wind,
          loading: c.sending,
          onPressed: c.sending ? null : ctrl.toggle,
        ),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Center(child: chip),
        ),
        if (statusAsync.hasError || (status != null && !status.available))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: NoteCard(
              icon: CupertinoIcons.exclamationmark_triangle_fill,
              iconColor: t.red,
              text: statusAsync.hasError
                  ? friendlyError(statusAsync.error!)
                  : (status?.reason ?? 'İklim durumu alınamadı.'),
              actionLabel: 'Yenile',
              onAction: () => ref.invalidate(climateStatusProvider),
            ),
          ),

        // --- Kadran + ± ---
        Padding(
          padding: const EdgeInsets.only(top: 28),
          child: SizedBox(
            height: 296,
            child: Stack(
              children: [
                Align(
                  alignment: Alignment.topCenter,
                  child: TempDial(
                    key: const Key('climate_temp_slider'),
                    value: c.target,
                    min: RouteShareConfig.minTempC,
                    max: RouteShareConfig.maxTempC,
                    onChanged: ctrl.setTarget,
                  ),
                ),
                Positioned(
                  left: 6,
                  right: 6,
                  top: 238,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GlassCircleButton(
                        key: const Key('climate_temp_minus'),
                        icon: CupertinoIcons.minus,
                        size: 58,
                        semanticLabel: 'Sıcaklığı azalt',
                        onPressed: c.target > RouteShareConfig.minTempC
                            ? () => ctrl.nudge(-1)
                            : null,
                      ),
                      GlassCircleButton(
                        key: const Key('climate_temp_plus'),
                        icon: CupertinoIcons.plus,
                        size: 58,
                        semanticLabel: 'Sıcaklığı artır',
                        onPressed: c.target < RouteShareConfig.maxTempC
                            ? () => ctrl.nudge(1)
                            : null,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // --- İç / Dış ---
        const SizedBox(height: 8),
        GlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              _InOut(label: 'İç', temp: summary?.insideTemp),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    height: 6,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFF5AC8FA),
                          Color(0xFF34C759),
                          Color(0xFFFF9500),
                        ],
                        stops: [0, .45, 1],
                      ),
                    ),
                  ),
                ),
              ),
              _InOut(label: 'Dış', temp: summary?.outsideTemp, end: true),
            ],
          ),
        ),

        const SizedBox(height: 12),
        NoteCard(
          iconColor: t.blue,
          text: c.on
              ? 'Sıcaklığı değiştirdiğinizde kendiliğinden uygulanır.'
              : 'Klimanın çalışmaya başlaması birkaç dakika sürebilir.',
        ),
      ],
    );
  }
}

class _InOut extends StatelessWidget {
  const _InOut({required this.label, required this.temp, this.end = false});

  final String label;
  final UnitValue? temp;
  final bool end;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: end
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          temp == null ? '—' : '${fmtNum(temp!.value)}°',
          style: t.inOutValue,
        ),
        Text(label, style: t.statLabel),
      ],
    );
  }
}
