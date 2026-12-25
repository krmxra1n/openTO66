/// Açılışta saklı oturum yüklenirken gösterilen ekran.
library;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/car_stage.dart';
import 'appearance/appearance_providers.dart';

class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final model = ref.watch(carModelProvider);
    final color = ref.watch(carColorProvider);
    return AppBackground(
      fadeBottom: false,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CarStage(model: model, color: color),
              const SizedBox(height: 28),
              Text('openTO66', style: t.largeTitle),
              const SizedBox(height: 22),
              const CupertinoActivityIndicator(radius: 12),
            ],
          ),
        ),
      ),
    );
  }
}
