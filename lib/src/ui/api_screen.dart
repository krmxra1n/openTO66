/// API: sunucu bilgilerini içeren dosyayı ekleme, değiştirme, kaldırma.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_profile.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_dialog.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'api_profile_providers.dart';
import 'ui_utils.dart';

class ApiScreen extends ConsumerStatefulWidget {
  const ApiScreen({super.key});

  @override
  ConsumerState<ApiScreen> createState() => _ApiScreenState();
}

class _ApiScreenState extends ConsumerState<ApiScreen> {
  /// Seçim, onay veya değişiklik sürüyor (düğmeler ikinci kez basılamaz).
  bool _busy = false;

  /// Dosya şu an değiştiriliyor (düğmede bekleme göstergesi).
  bool _applying = false;
  String? _error;

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await job();
    } on ApiProfileFormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'İşlem tamamlanamadı. Tekrar deneyin.';
    }
    if (!mounted) {
      // Oturum kapanınca sayfa da kapanır; hata yine de söylenir.
      if (error != null) _say(messenger, error);
      return;
    }
    setState(() {
      _busy = false;
      _applying = false;
      _error = error;
    });
  }

  Future<void> _pick() => _run(() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final bytes = await ref.read(apiFilePickerProvider)();
    if (bytes == null || !mounted) return;
    final next = ApiProfile.fromBytes(bytes);
    final current = ref.read(apiProfileProvider);
    if (next.source == current?.source) {
      _say(messenger, 'Bu API dosyası zaten ekli');
      return;
    }
    final servers = next.serverHosts.difference({next.loginHost}).join('\n');
    final ok = await _ask(
      title: 'API dosyası eklensin mi?',
      message:
          'Giriş sayfası:\n${next.loginHost}\n\nSunucular:\n$servers\n\n'
          'Hesabınıza bu adresler üzerinden erişilir. Yalnızca güvendiğiniz '
          'bir dosyayı ekleyin.'
          '${current == null ? '' : ' Açık oturum kapatılır.'}',
      action: 'Ekle',
    );
    if (!ok) return;
    await _apply(container, next);
    _say(messenger, 'API dosyası eklendi');
    // Giriş ekranından gelindiyse oraya dönülür.
    if (mounted && current == null) await Navigator.of(context).maybePop();
  });

  Future<void> _remove() => _run(() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await _ask(
      title: 'API dosyası kaldırılsın mı?',
      message:
          'Oturum kapatılır. Dosyayı yeniden ekleyene kadar giriş yapılamaz.',
      action: 'Kaldır',
      destructive: true,
    );
    if (!ok) return;
    await _apply(container, null);
    _say(messenger, 'API dosyası kaldırıldı');
  });

  Future<void> _apply(ProviderContainer container, ApiProfile? next) {
    if (mounted) setState(() => _applying = true);
    return container.read(apiProfileProvider.notifier).replace(container, next);
  }

  void _say(ScaffoldMessengerState? messenger, String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _ask({
    required String title,
    required String message,
    required String action,
    bool destructive = false,
  }) async =>
      await showGlassDialog<bool>(
        context,
        builder: (ctx) => GlassDialog(
          title: title,
          content: Text(
            message,
            textAlign: TextAlign.center,
            style: ctx.tokens.dialogMessage,
          ),
          actions: [
            GlassDialogButton(
              label: 'Vazgeç',
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            GlassDialogButton(
              key: const Key('api_confirm'),
              primary: true,
              destructive: destructive,
              label: action,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final profile = ref.watch(apiProfileProvider);
    return ScreenScaffold(
      title: 'API',
      children: [
        const SizedBox(height: 6),
        if (profile == null)
          const NoteCard(
            icon: CupertinoIcons.doc_text_fill,
            title: 'API dosyası gerekli',
            text:
                'Uygulama sunucu bilgisi içermez. Araca ve hesabınıza '
                'bağlanabilmesi için API dosyasını (.json) ekleyin.',
          )
        else
          GroupedList(
            children: [
              ListRow(
                key: const Key('api_active'),
                icon: CupertinoIcons.checkmark_circle_fill,
                iconColor: t.green,
                title: profile.name,
                subtitle: 'Etkin',
              ),
              ListRow(
                icon: CupertinoIcons.person_crop_circle_fill,
                iconColor: t.blue,
                title: 'Giriş sayfası',
                subtitle: profile.loginHost,
              ),
              ListRow(
                icon: CupertinoIcons.cloud_fill,
                iconColor: t.blue,
                title: 'Sunucular',
                subtitle: profile.serverHosts
                    .difference({profile.loginHost})
                    .join('\n'),
              ),
            ],
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          NoteCard(
            key: const Key('api_error'),
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            iconColor: t.red,
            text: _error!,
          ),
        ],
        const SizedBox(height: 18),
        PrimaryButton(
          key: const Key('api_pick'),
          label: profile == null ? 'Dosya seç' : 'Dosyayı değiştir',
          icon: CupertinoIcons.folder_fill,
          loading: _applying,
          onPressed: _busy ? null : _pick,
        ),
        if (profile != null) ...[
          const SizedBox(height: 18),
          GroupedList(
            children: [
              ListRow(
                key: const Key('api_remove'),
                icon: CupertinoIcons.trash_fill,
                iconColor: RowIconColors.danger,
                title: 'API dosyasını kaldır',
                titleColor: t.red,
                onTap: _busy ? null : _remove,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
