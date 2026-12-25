/// API dosyasını seçme, etkinleştirme ve kaldırma.
library;

import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../core/api_profile.dart';
import 'appearance/appearance_providers.dart';
import 'sign_out.dart';

/// Kullanıcının seçtiği dosyanın içeriği; vazgeçerse `null`.
typedef ApiFilePicker = Future<Uint8List?> Function();

final apiFilePickerProvider = Provider<ApiFilePicker>(
  (ref) => () async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'JSON',
          extensions: ['json'],
          // Android bazı uygulamalardan gelen .json dosyasını genel türle verir.
          mimeTypes: [
            'application/json',
            'text/plain',
            'application/octet-stream',
          ],
          uniformTypeIdentifiers: ['public.json', 'public.data'],
        ),
      ],
    );
    if (file == null) return null;
    if (await file.length() > ApiProfile.maxBytes) {
      throw const ApiProfileFormatException('Bu dosya bir API dosyası değil.');
    }
    return file.readAsBytes();
  },
);

/// Etkin API dosyası; `null` → henüz eklenmedi.
final apiProfileProvider =
    StateNotifierProvider<ApiProfileController, ApiProfile?>(
      (ref) => ApiProfileController(
        ApiProfileStore(ref.watch(sharedPreferencesProvider)),
      ),
    );

class ApiProfileController extends StateNotifier<ApiProfile?> {
  ApiProfileController(this._store) : super(ApiProfile.active);

  final ApiProfileStore _store;

  /// Dosyayı değiştirir veya ([next] null ise) kaldırır.
  ///
  /// Eski oturum anahtarı yeni sunucuya gitmesin diye önce oturum kapatılır;
  /// kapatılamazsa dosya değişmez.
  Future<void> replace(ProviderContainer container, ApiProfile? next) async {
    if (next?.source == state?.source) return;
    final status = container.read(authControllerProvider).status;
    if (status != AuthStatus.unauthenticated) await signOut(container);
    if (next == null) {
      await _store.clear();
    } else {
      await _store.save(next);
    }
    ApiProfile.active = next;
    if (mounted) state = next;
  }
}
