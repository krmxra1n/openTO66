/// Giriş ekranı — "Bağımsız giriş" (OAuth2 + PKCE; auth modülü yürütür).
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/car_stage.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'api_profile_providers.dart';
import 'appearance/appearance_providers.dart';
import 'route_send.dart';

class LoginScreen extends ConsumerWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final t = context.tokens;
    final hasApi = ref.watch(apiProfileProvider) != null;
    final busy = auth.status == AuthStatus.authenticating;
    final model = ref.watch(carModelProvider);
    final color = ref.watch(carColorProvider);

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 34),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CarStage(model: model, color: color),
                    const SizedBox(height: 18),
                    Text(
                      'openTO66',
                      textAlign: TextAlign.center,
                      style: t.largeTitle,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Kendi aracın için bağımsız istemci',
                      textAlign: TextAlign.center,
                      style: t.bodySecondary,
                    ),
                    const SizedBox(height: 30),
                    if (hasApi)
                      PrimaryButton(
                        key: const Key('login_button'),
                        label: busy ? 'Giriş yapılıyor…' : 'Bağımsız giriş',
                        icon: busy
                            ? null
                            : CupertinoIcons.person_crop_circle_fill,
                        loading: busy,
                        onPressed: busy
                            ? null
                            : () => ref
                                  .read(authControllerProvider.notifier)
                                  .login(),
                      )
                    else
                      PrimaryButton(
                        key: const Key('login_add_api'),
                        label: 'API dosyası ekle',
                        icon: CupertinoIcons.doc_text_fill,
                        onPressed: () => context.push(AppRoutes.api),
                      ),
                    if (hasApi && !busy)
                      TextButton(
                        key: const Key('login_api'),
                        onPressed: () => context.push(AppRoutes.api),
                        child: const Text('API ayarları'),
                      ),
                    if (auth.error != null && !busy) ...[
                      const SizedBox(height: 12),
                      Text(
                        auth.error!,
                        textAlign: TextAlign.center,
                        style: t.note.copyWith(color: t.red),
                      ),
                    ],
                    if (ref.watch(pendingShareProvider) != null) ...[
                      const SizedBox(height: 14),
                      const NoteCard(
                        key: Key('login_pending_share'),
                        icon: CupertinoIcons.paperplane_fill,
                        text:
                            'Paylaştığınız konum, giriş yaptığınızda araca '
                            'gönderilecek.',
                      ),
                    ],
                    const SizedBox(height: 22),
                    NoteCard(
                      text: hasApi
                          ? 'Bu uygulama araç üreticisinin resmi uygulaması '
                                'DEĞİLDİR. Yalnızca kendi hesabınız ve kendi '
                                'aracınız için bağımsız bir istemcidir. Oturum '
                                'açmak için üreticinin giriş sayfası tarayıcıda '
                                'açılır; parolanız bu uygulamaya girilmez.'
                          : 'Bu uygulama araç üreticisinin resmi uygulaması '
                                'DEĞİLDİR ve sunucu bilgisi içermez. Giriş '
                                'yapabilmek için önce API dosyasını (.json) '
                                'ekleyin.',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
