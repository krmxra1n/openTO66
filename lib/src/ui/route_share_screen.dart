/// Rota sekmesi: harita bağlantısını paylaş veya yapıştır → hedef bulunur →
/// araca gönderilir. Akış `route_send.dart` içindedir; koordinat değerleri
/// ekranda gösterilmez.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoTextField;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/map_url_parser.dart';
import '../cloud/models.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'route_send.dart';
import 'ui_utils.dart';

class RouteShareScreen extends ConsumerStatefulWidget {
  const RouteShareScreen({super.key});

  @override
  ConsumerState<RouteShareScreen> createState() => _RouteShareScreenState();
}

class _RouteShareScreenState extends ConsumerState<RouteShareScreen> {
  late final _urlCtrl = TextEditingController(
    text: ref.read(routeSendProvider).text,
  );

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Panoda bir harita bağlantısı yok.')),
      );
      return;
    }
    // Yapıştırmak yeterli: hedef hemen bulunur, geriye göndermek kalır.
    await ref.read(routeSendProvider.notifier).find(text);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final route = ref.watch(currentRouteProvider);
    final send = ref.watch(routeSendProvider);
    final ctrl = ref.read(routeSendProvider.notifier);
    final dest = send.destination;
    final hasUrl = _urlCtrl.text.trim().isNotEmpty;
    // Paylaş menüsünden gelen metin alanda da görünür.
    ref.listen(routeSendProvider.select((s) => s.text), (_, text) {
      if (_urlCtrl.text != text) setState(() => _urlCtrl.text = text);
    });

    return ScreenScaffold(
      tabTitle: 'Rota',
      onRefresh: () async {
        ref.invalidate(currentRouteProvider);
        try {
          await ref.read(currentRouteProvider.future);
        } catch (_) {
          // Hata gövdede gösterilir.
        }
      },
      children: [
        // --- Araca hedef gönder ---
        GlassCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Araca hedef gönder', style: t.rowTitle),
              const SizedBox(height: 2),
              Text(
                defaultTargetPlatform == TargetPlatform.android
                    ? 'Haritada Paylaş\'a dokunup openTO66\'yı seçin ya da '
                          'bağlantıyı buraya yapıştırın.'
                    : 'Haritada yeri paylaşıp bağlantıyı kopyalayın, sonra '
                          'buraya yapıştırın.',
                style: t.rowSub.copyWith(height: 1.4),
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                key: const Key('route_url_field'),
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                placeholder: 'Harita bağlantısı',
                style: t.body,
                placeholderStyle: t.bodySecondary.copyWith(color: t.label3),
                cursorColor: t.blue,
                padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
                decoration: BoxDecoration(
                  color: t.fill,
                  borderRadius: BorderRadius.circular(12),
                ),
                suffix: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: hasUrl
                      ? _FieldIconButton(
                          key: const Key('route_clear_button'),
                          icon: CupertinoIcons.xmark_circle_fill,
                          label: 'Temizle',
                          onTap: () => setState(() {
                            _urlCtrl.clear();
                            ctrl.edit('');
                          }),
                        )
                      : _FieldIconButton(
                          key: const Key('route_paste_button'),
                          icon: CupertinoIcons.doc_on_clipboard,
                          label: 'Yapıştır',
                          onTap: _paste,
                        ),
                ),
                enabled: send.phase != RouteSendPhase.sending,
                onSubmitted: ctrl.find,
                onChanged: (v) => setState(() => ctrl.edit(v)),
              ),
              if (dest != null) ...[
                const SizedBox(height: 12),
                _Destination(state: send, destination: dest),
              ],
              if (send.error != null) ...[
                const SizedBox(height: 10),
                Text(
                  send.error!,
                  key: const Key('route_error'),
                  style: t.note.copyWith(color: t.red),
                ),
              ],
              const SizedBox(height: 14),
              // Düğme hep görünür; hedef henüz bulunmadıysa önce onu bulur.
              PrimaryButton(
                key: const Key('route_share_button'),
                label: switch (send.phase) {
                  RouteSendPhase.finding => 'Hedef bulunuyor…',
                  RouteSendPhase.sending => 'Gönderiliyor…',
                  _ => 'Araca gönder',
                },
                icon: CupertinoIcons.paperplane_fill,
                loading: send.busy,
                onPressed: send.busy
                    ? null
                    : send.canSend
                    ? ctrl.send
                    : hasUrl
                    ? () => ctrl.findAndSend(_urlCtrl.text)
                    : null,
              ),
            ],
          ),
        ),

        const SectionLabel('Araçtaki rota'),
        AsyncBody<CompanionRoute?>(
          value: route,
          onRetry: () => ref.invalidate(currentRouteProvider),
          builder: (context, r) => _RouteSummary(route: r),
        ),
      ],
    );
  }
}

/// Bulunan hedef: ad, adres ve gönderim durumu.
class _Destination extends StatelessWidget {
  const _Destination({required this.state, required this.destination});

  final RouteSendState state;
  final MapDestination destination;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final d = destination;
    final sent = state.phase == RouteSendPhase.sent;
    final name = d.name ?? 'Seçilen konum';
    final address = d.address.formatted;
    final note = sent
        ? 'Araca gönderildi'
        : !d.hasCoordinates
        ? 'Konumu bulunamadı'
        : !d.certain
        ? 'Doğru yerse "Araca gönder"e dokunun'
        : 'Araçtaki rotanın yerini alır';
    return Row(
      key: const Key('route_destination'),
      children: [
        RowIconBox(
          icon: sent
              ? CupertinoIcons.checkmark_alt
              : CupertinoIcons.location_solid,
          color: sent
              ? t.green
              : d.hasCoordinates
              ? RowIconColors.route
              : RowIconColors.neutral,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.rowTitle,
              ),
              if (address.isNotEmpty && !name.contains(address))
                Text(
                  address,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.rowSub,
                ),
              Text(
                note,
                style: sent ? t.rowSub.copyWith(color: t.green) : t.rowSub,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Metin alanı sonundaki küçük ikon düğmesi.
class _FieldIconButton extends StatelessWidget {
  const _FieldIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 20, color: t.blue),
        ),
      ),
    );
  }
}

class _RouteSummary extends StatelessWidget {
  const _RouteSummary({required this.route});

  final CompanionRoute? route;

  @override
  Widget build(BuildContext context) {
    final r = route;
    if (r == null || !r.hasRoute) {
      return const NoteCard(
        icon: CupertinoIcons.info_circle_fill,
        text: 'Araçta kayıtlı rota yok.',
      );
    }
    return GroupedList(
      inset: 14,
      children: [
        ListRow(title: 'Hedef', value: r.destinationName ?? 'Seçilen konum'),
        // Boş alanlar satır kaplamaz.
        if (r.destinationAddress case final a? when a.isNotEmpty)
          ListRow(title: 'Adres', value: a),
        if (r.startingPoint?.placeName case final n? when n.isNotEmpty)
          ListRow(title: 'Başlangıç', value: n),
        if (r.waypoints.isNotEmpty)
          ListRow(title: 'Ara nokta', value: '${r.waypoints.length}'),
      ],
    );
  }
}
