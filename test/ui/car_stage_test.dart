// Araç sahnesi: duruş, geçişler, şarj akışı ve hareketi azalt.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/car_catalog.dart';
import 'package:opento66/src/ui/car_pose.dart';
import 'package:opento66/src/widgets/car_stage.dart';

Widget _stage({
  CarModel model = CarModel.suv,
  CarPose pose = const CarPose(),
  bool charging = false,
  bool reduce = false,
}) => MaterialApp(
  theme: AppTheme.light(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduce),
    child: Center(
      child: CarStage(
        model: model,
        color: model.defaultColor,
        pose: pose,
        charging: charging,
      ),
    ),
  ),
);

CarStageState _state(WidgetTester t) =>
    t.state<CarStageState>(find.byType(CarStage));

void main() {
  test('duruş yalnızca ilgili komutla değişir', () {
    final p = const CarPose()
        .after(CarCommand.doorOpen)
        .after(CarCommand.etgOpen);
    expect((p.doorsOpen, p.trunkOpen), (true, true));
    final q = p.after(CarCommand.doorClose);
    expect((q.locked, q.trunkOpen), (true, true));
    expect(q.after(CarCommand.etgClose).trunkOpen, isFalse);
  });

  for (final m in CarModel.values) {
    testWidgets('${m.id}: kapı ve bagaj açılıp kapanır, sonra durur', (
      tester,
    ) async {
      await tester.pumpWidget(_stage(model: m));
      expect((_state(tester).doorsValue, _state(tester).trunkValue), (0, 0));

      await tester.pumpWidget(
        _stage(model: m, pose: const CarPose(locked: false, trunkOpen: true)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(_state(tester).trunkValue, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect((_state(tester).doorsValue, _state(tester).trunkValue), (1, 1));

      await tester.pumpWidget(
        _stage(model: m, pose: const CarPose(locked: true)),
      );
      await tester.pumpAndSettle();
      expect((_state(tester).doorsValue, _state(tester).trunkValue), (0, 0));
      expect(tester.hasRunningAnimations, isFalse);
    });
  }

  testWidgets('ilk çizimde duruş hazır gelir', (tester) async {
    await tester.pumpWidget(
      _stage(pose: const CarPose(trunkOpen: true, started: true)),
    );
    expect((_state(tester).trunkValue, _state(tester).lightValue), (1, 1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('enerji yalnızca şarj sürerken akar', (tester) async {
    await tester.pumpWidget(_stage(charging: true));
    expect(_state(tester).chargeValue, 1);
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(_stage());
    await tester.pumpAndSettle();
    expect(_state(tester).chargeValue, 0);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('hareketi azalt: duruş anında, animasyonsuz', (tester) async {
    await tester.pumpWidget(_stage(reduce: true));
    await tester.pumpWidget(
      _stage(reduce: true, charging: true, pose: const CarPose(locked: false)),
    );
    expect((_state(tester).chargeValue, _state(tester).doorsValue), (1, 1));
    await tester.pump(const Duration(milliseconds: 400)); // Tema geçişi biter.
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('erişilebilir ad renk, gövde ve durumu söyler', (tester) async {
    await tester.pumpWidget(_stage(pose: const CarPose(trunkOpen: true)));
    expect(find.bySemanticsLabel('Gri SUV, bagaj açık'), findsOneWidget);
  });
}
