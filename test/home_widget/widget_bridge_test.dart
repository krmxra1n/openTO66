// Widget köprüsü: sahte depolama ile yazma/yenileme, görsel önbelleği,
// görünüm çözümleme, arka plan sink'i ve gerçek asset → PNG dönüşümü.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/background/background_runner.dart';
import 'package:opento66/src/home_widget/widget_bridge.dart';
import 'package:opento66/src/home_widget/widget_snapshot.dart';
import 'package:opento66/src/ui/appearance/car_catalog.dart';

class _FakeStorage implements WidgetStorage {
  _FakeStorage(this.dir);

  final Directory dir;
  final Map<String, Object?> data = {};
  final List<DateTime?> refreshes = [];
  int cancels = 0;
  int fileWrites = 0;

  @override
  Future<void> write(Map<String, Object?> values) async {
    for (final e in values.entries) {
      if (e.value == null) {
        data.remove(e.key);
      } else {
        data[e.key] = e.value;
      }
    }
  }

  @override
  Future<String?> readString(String key) async => data[key] as String?;

  @override
  Future<String> saveFile(String key, Uint8List bytes) async {
    fileWrites++;
    final f = File('${dir.path}/$key.png')..writeAsBytesSync(bytes);
    data[key] = f.path;
    return f.path;
  }

  @override
  Future<void> refresh({DateTime? staleCheckAt}) async =>
      refreshes.add(staleCheckAt);

  @override
  Future<void> cancelScheduled() async => cancels++;
}

class _ThrowingStorage extends _FakeStorage {
  _ThrowingStorage(super.dir);

  @override
  Future<void> write(Map<String, Object?> values) =>
      throw PlatformException(code: 'x');
}

final _now = DateTime(2026, 12, 21, 12, 0);
final _png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);

WidgetSnapshot _snap({CarModel model = CarModel.suv, String color = 'gri'}) =>
    WidgetSnapshot.build(
      model: model,
      color: model.resolveColor(color),
      now: _now,
      soc: 54,
      rangeKm: 131,
      dataAt: _now.subtract(const Duration(minutes: 5)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _FakeStorage storage;
  late List<String> rendered;
  late WidgetPublisher publisher;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tw_test');
    storage = _FakeStorage(dir);
    rendered = [];
    publisher = WidgetPublisher(
      storage: storage,
      clock: () => _now,
      imageRenderer: (asset) async {
        rendered.add(asset);
        return _png;
      },
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'publish: veri + görsel yazılır, widget yenilenir, soluk için plan kurulur',
    () async {
      expect(await publisher.publish(_snap()), isTrue);
      expect(storage.data[WidgetKeys.soc], 54);
      expect(storage.data[WidgetKeys.carId], 'suv_gri');
      expect(
        File(storage.data[WidgetKeys.carFile]! as String).existsSync(),
        isTrue,
      );
      expect(rendered, ['assets/cars/suv_gri.png']);
      // updatedAt + 2 sa + 1 dk
      expect(
        storage.refreshes.single,
        _now
            .subtract(const Duration(minutes: 5))
            .add(const Duration(hours: 2, minutes: 1)),
      );
    },
  );

  test(
    'aynı model/renk için görsel yeniden üretilmez; değişince üretilir',
    () async {
      await publisher.publish(_snap());
      await publisher.publish(_snap());
      expect(rendered.length, 1);
      expect(storage.fileWrites, 1);
      await publisher.publishAppearance(
        CarModel.sedan,
        CarModel.sedan.resolveColor('mavi'),
      );
      expect(rendered.last, 'assets/cars/sedan_mavi.png');
      expect(storage.data[WidgetKeys.model], 'Sedan');
      expect(storage.data[WidgetKeys.colorId], 'mavi');
      expect(storage.data[WidgetKeys.carId], 'sedan_mavi');
    },
  );

  test('görsel dosyası silinmişse yeniden yazılır', () async {
    await publisher.publish(_snap());
    File(storage.data[WidgetKeys.carFile]! as String).deleteSync();
    await publisher.publish(_snap());
    expect(rendered.length, 2);
  });

  test('eski veri için plan kurulmaz (zaten soluk)', () async {
    final old = WidgetSnapshot.build(
      model: CarModel.suv,
      color: CarModel.suv.defaultColor,
      now: _now,
      soc: 10,
      dataAt: _now.subtract(const Duration(hours: 5)),
    );
    await publisher.publish(old);
    expect(storage.refreshes.single, isNull);
  });

  test(
    'clear: tüm veri silinir, plan iptal edilir, widget yenilenir',
    () async {
      await publisher.publish(_snap());
      expect(await publisher.clear(), isTrue);
      for (final k in WidgetKeys.data) {
        expect(storage.data.containsKey(k), isFalse, reason: k);
      }
      expect(storage.cancels, 1);
    },
  );

  test('hatalar dışarı sızmaz (platform/dönüştürücü)', () async {
    final bad = WidgetPublisher(
      storage: _ThrowingStorage(dir),
      clock: () => _now,
      imageRenderer: (_) async => _png,
    );
    expect(await bad.publish(_snap()), isFalse);
    final bad2 = WidgetPublisher(
      storage: storage,
      clock: () => _now,
      imageRenderer: (_) async => throw StateError('png'),
    );
    expect(await bad2.publish(_snap(color: 'siyah')), isFalse);
    // Sıra bozulmaz: sonraki yazma çalışır.
    expect(await publisher.publish(_snap()), isTrue);
  });

  group('resolveAppearance', () {
    test('elle seçim özetten tahmini ezer', () {
      final (m, c) = resolveAppearance(
        const AppearanceChoice(modelId: 'sedan', colorId: 'adacayi'),
        summaryModel: 'MODELX',
      );
      expect(m, CarModel.sedan);
      expect(c.id, 'adacayi');
    });

    test('seçim yoksa özet modelinden tahmin; renk modelde yoksa Gri', () {
      final (m, c) = resolveAppearance(
        const AppearanceChoice(colorId: 'mavi'),
        summaryModel: 'Test MODELX',
      );
      expect(m, CarModel.suv);
      expect(c.id, 'gri');
      final (m2, _) = resolveAppearance(
        const AppearanceChoice(),
        summaryModel: 'Test MODELS V2',
      );
      expect(m2, CarModel.sedan);
    });

    test('özet modeli yoksa son yazılan korunur; hiçbiri yoksa SUV', () {
      final (m, _) = resolveAppearance(
        const AppearanceChoice(lastModelId: 'sedan'),
      );
      expect(m, CarModel.sedan);
      final (m2, c2) = resolveAppearance(const AppearanceChoice());
      expect(m2, CarModel.suv);
      expect(c2.id, 'gri');
    });
  });

  test(
    'arka plan sink: RunSnapshot → widget verisi (tercihler prefs\'ten)',
    () async {
      SharedPreferences.setMockInitialValues({
        'ui.carModel': 'sedan',
        'ui.carColor': 'mavi',
      });
      final prefs = await SharedPreferences.getInstance();
      final sink = HomeWidgetSnapshotSink(publisher: publisher, prefs: prefs);
      await sink.onSnapshot(
        RunSnapshot(
          model: 'Test MODELX',
          soc: 61,
          rangeKm: 210.4,
          charging: true,
          powerKw: 11.2,
          finishAt: _now.add(const Duration(minutes: 95)),
          dataAt: _now.subtract(const Duration(minutes: 1)),
          now: _now,
          targetPercent: 80,
        ),
      );
      expect(storage.data[WidgetKeys.model], 'Sedan');
      expect(storage.data[WidgetKeys.colorId], 'mavi');
      expect(storage.data[WidgetKeys.soc], 61);
      expect(storage.data[WidgetKeys.rangeKm], 210);
      expect(storage.data[WidgetKeys.power], '11,2 kW');
      expect(storage.data[WidgetKeys.remaining], "%80'e 1 sa 35 dk");
      expect(storage.data[WidgetKeys.eta], '~13:35');
    },
  );

  test('gerçek asset: küçük, geçerli PNG (genişlik ≤ 520)', () async {
    final bytes = await renderCarPng('assets/cars/suv_gri.png');
    expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    // IHDR genişliği (bayt 16..19).
    final width = ByteData.sublistView(bytes, 16, 20).getUint32(0);
    expect(width, kWidgetCarImageWidth);
    expect(bytes.length, lessThan(600 * 1024));
  });

  test('her model/renk için asset mevcut', () {
    for (final m in CarModel.values) {
      for (final c in m.colors) {
        expect(
          File(carAssetPath(m, c)).existsSync(),
          isTrue,
          reason: '${m.id}_${c.id}',
        );
      }
    }
  });
}
