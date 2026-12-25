/// Widget verisini `home_widget` ile yazar ve widget'ları yeniden çizdirir.
///
/// Araç görseli (gerekçe): Flutter asset'i (`assets/cars/*.png`, 800×424) native
/// tarafın okuyabileceği KÜÇÜK bir PNG'ye (genişlik 520 px) çevrilir ve
/// `HomeWidget.saveFile` ile Android'de uygulama dosya alanına, iOS'ta App Group
/// kapsayıcısına yazılır. Böylece (1) ağdan indirme yoktur, (2) 14 görselin
/// hepsini native pakete kopyalayıp senkron tutmak gerekmez, (3) RemoteViews /
/// WidgetKit bellek sınırları için küçültme tek yerde yapılır, (4) yalnızca
/// seçili model/renk diskte tutulur. Görsel, model/renk değişmedikçe yeniden
/// yazılmaz.
///
/// GÜVENLİK: Yazılan her şey [WidgetSnapshot]'tan gelir (VIN/plaka/konum/token
/// yok). Bu katman hiçbir ağ çağrısı yapmaz.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_connectivity/watch_connectivity.dart';

import '../background/background_runner.dart';
import '../ui/appearance/appearance_providers.dart' show PrefKeys;
import '../ui/appearance/car_catalog.dart';
import 'app_group.dart';
import 'widget_snapshot.dart';

const String _android = 'dev.opento66.app.OpenTo66';

/// Android AppWidgetProvider sınıfları (tam nitelikli ad).
const List<String> kAndroidWidgetProviders = [
  '${_android}SmallWidgetProvider',
  '${_android}MediumWidgetProvider',
  '${_android}BatteryWidgetProvider',
  '${_android}ChargeWidgetProvider',
  '${_android}ClimateWidgetProvider',
  '${_android}TiresWidgetProvider',
  '${_android}ShortcutsWidgetProvider',
];

/// iOS `Widget.kind` adları (`ios/OpenTo66Widget` ile aynı olmalı).
const List<String> kIosWidgetKinds = [
  'OpenTo66Widget',
  'OpenTo66Battery',
  'OpenTo66Charge',
  'OpenTo66Climate',
  'OpenTo66Tires',
  'OpenTo66Shortcuts',
];

/// Araç görselinin PNG genişliği (px).
const int kWidgetCarImageWidth = 520;

/// Düşük seviye depolama (testlerde sahte ile değiştirilir).
abstract class WidgetStorage {
  /// Değerler: int / String / bool; `null` anahtarı siler.
  Future<void> write(Map<String, Object?> values);

  Future<String?> readString(String key);

  /// PNG'yi widget'ın okuyabileceği alana yazar; yolu döner.
  Future<String> saveFile(String key, Uint8List bytes);

  /// Widget'ları yeniden çizdirir; [staleCheckAt] verilirse (Android) o anda
  /// bir kez daha çizdirilmek üzere planlanır (soluk gösterim için).
  Future<void> refresh({DateTime? staleCheckAt});

  /// Planlanmış yeniden çizdirmeleri iptal eder.
  Future<void> cancelScheduled();
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Gerçek `home_widget` uygulaması. Her izolatta (ön plan, WorkManager,
/// canlı servis) ayrı örnek kullanılır; iOS App Group kimliği her izolatta
/// ayarlanır.
class HomeWidgetStorage implements WidgetStorage {
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    if (_isIos) await HomeWidget.setAppGroupId(await resolveAppGroupId());
    _ready = true;
  }

  @override
  Future<void> write(Map<String, Object?> values) async {
    await _init();
    for (final e in values.entries) {
      await HomeWidget.saveWidgetData<Object>(
        e.key,
        e.value,
        deleteFile: false,
      );
    }
  }

  @override
  Future<String?> readString(String key) async {
    await _init();
    return HomeWidget.getWidgetData<String>(key);
  }

  @override
  Future<String> saveFile(String key, Uint8List bytes) async {
    await _init();
    return HomeWidget.saveFile(key, bytes, extension: 'png');
  }

  @override
  Future<void> refresh({DateTime? staleCheckAt}) async {
    await _init();
    if (_isAndroid) {
      for (final p in kAndroidWidgetProviders) {
        await HomeWidget.updateWidget(qualifiedAndroidName: p);
        if (staleCheckAt != null) {
          await HomeWidget.scheduleWidgetUpdates([
            staleCheckAt,
          ], qualifiedAndroidName: p);
        }
      }
    } else if (_isIos) {
      for (final kind in kIosWidgetKinds) {
        await HomeWidget.updateWidget(iOSName: kind);
      }
    }
  }

  @override
  Future<void> cancelScheduled() async {
    if (!_isAndroid) return;
    for (final p in kAndroidWidgetProviders) {
      await HomeWidget.cancelScheduledWidgetUpdates(qualifiedAndroidName: p);
    }
  }
}

/// Ana ekranda / kilit ekranında en az bir openTO66 widget'ı kurulu mu?
/// Android: `AppWidgetManager` (home_widget `getInstalledWidgets`); iOS:
/// `WidgetCenter.getCurrentConfigurations`. Eşli Apple Watch da widget sayılır:
/// kadranındaki pil yüzdesi aynı arka plan yenilemesiyle tazelenir.
/// Hata veya platform yoksa false.
Future<bool> hasInstalledWidgets() async {
  if (!_isAndroid && !_isIos) return false;
  if (_isIos && await _hasPairedWatch()) return true;
  try {
    final list = await HomeWidget.getInstalledWidgets();
    return list.any(
      (w) =>
          kIosWidgetKinds.contains(w.iOSKind) ||
          (w.androidClassName ?? '').contains('OpenTo66'),
    );
  } on Object {
    return false;
  }
}

Future<bool> _hasPairedWatch() async {
  try {
    final watch = WatchConnectivity();
    return await watch.isSupported && await watch.isPaired;
  } on Object {
    return false;
  }
}

/// `assets/cars/*.png` → küçük PNG baytları.
Future<Uint8List> renderCarPng(
  String assetPath, {
  int width = kWidgetCarImageWidth,
}) async {
  final data = await rootBundle.load(assetPath);
  final codec = await ui.instantiateImageCodec(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    targetWidth: width,
  );
  try {
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    if (png == null) throw StateError('PNG üretilemedi');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    codec.dispose();
  }
}

/// Anlık görüntüyü yazar, görseli gerekirse günceller, widget'ları yeniler.
/// Hiçbir hata dışarı sızmaz (widget yazılamazsa uygulama/tur etkilenmez).
class WidgetPublisher {
  WidgetPublisher({
    WidgetStorage? storage,
    Future<Uint8List> Function(String assetPath)? imageRenderer,
    DateTime Function()? clock,
  }) : _storage = storage ?? HomeWidgetStorage(),
       _render = imageRenderer ?? renderCarPng,
       _clock = clock ?? DateTime.now;

  final WidgetStorage _storage;
  final Future<Uint8List> Function(String assetPath) _render;
  final DateTime Function() _clock;

  /// Aynı izolatta yazmaları sıraya dizer.
  Future<void> _tail = Future<void>.value();

  Future<bool> _serial(Future<void> Function() job) {
    final c = Completer<bool>();
    _tail = _tail.then((_) async {
      try {
        await job();
        c.complete(true);
      } on Object {
        // İçerik loglanmaz; widget yazılamadı.
        c.complete(false);
      }
    });
    return c.future;
  }

  /// Veriyi ve (gerekirse) araç görselini yazıp widget'ları yeniler.
  Future<bool> publish(WidgetSnapshot s) => _serial(() async {
    final now = _clock();
    await _ensureCarImage(s.model, s.colorId);
    await _storage.write(s.toStorage(now: now));
    final staleAt = s.updatedAt.add(
      kWidgetStaleAfter + const Duration(minutes: 1),
    );
    await _storage.refresh(staleCheckAt: staleAt.isAfter(now) ? staleAt : null);
  });

  /// Yalnızca model/renk değişti: görseli ve model/renk alanlarını günceller.
  Future<bool> publishAppearance(CarModel model, CarColorSpec color) =>
      _serial(() async {
        await _ensureCarImage(model, color.id);
        await _storage.write(<String, Object?>{
          WidgetKeys.schema: kWidgetSchemaVersion,
          WidgetKeys.model: model.displayName,
          WidgetKeys.colorId: color.id,
        });
        await _storage.refresh();
      });

  /// Çıkışta: tüm widget verisini siler (widget "Uygulamayı aç" gösterir).
  Future<bool> clear() => _serial(() async {
    await _storage.write(<String, Object?>{
      for (final k in WidgetKeys.data) k: null,
    });
    await _storage.cancelScheduled();
    await _storage.refresh();
  });

  /// Widget'a en son yazılan model kimliği ("suv"); yoksa null.
  Future<String?> lastModelId() async {
    try {
      return (await _storage.readString(WidgetKeys.model))?.toLowerCase();
    } on Object {
      return null;
    }
  }

  Future<void> _ensureCarImage(CarModel model, String colorId) async {
    final spec = model.resolveColor(colorId);
    final id = '${model.id}_${spec.id}';
    final stored = await _storage.readString(WidgetKeys.carId);
    final path = await _storage.readString(WidgetKeys.carFile);
    if (stored == id && path != null && File(path).existsSync()) return;
    final bytes = await _render(carAssetPath(model, spec));
    await _storage.saveFile(WidgetKeys.carFile, bytes);
    await _storage.write(<String, Object?>{WidgetKeys.carId: id});
  }
}

/// Arka plan turu sonunda widget'ı günceller (`BackgroundHooks.snapshotSink`).
/// Model/renk tercihi `shared_preferences`'tan okunur (ön planla aynı anahtarlar).
class HomeWidgetSnapshotSink implements SnapshotSink {
  HomeWidgetSnapshotSink({WidgetPublisher? publisher, this._prefs})
    : _publisher = publisher ?? WidgetPublisher();

  final WidgetPublisher _publisher;
  final SharedPreferences? _prefs;

  Future<AppearanceChoice> _readAppearance() async {
    final p = _prefs ?? await SharedPreferences.getInstance();
    if (_prefs == null) await p.reload();
    return AppearanceChoice(
      modelId: p.getString(PrefKeys.carModel),
      colorId: p.getString(PrefKeys.carColor),
      lastModelId: await _publisher.lastModelId(),
    );
  }

  @override
  Future<void> onSnapshot(RunSnapshot snapshot) async {
    final (model, color) = resolveAppearance(
      await _readAppearance(),
      summaryModel: snapshot.model,
    );
    await _publisher.publish(
      WidgetSnapshot.build(
        model: model,
        color: color,
        now: snapshot.now,
        soc: snapshot.soc,
        rangeKm: snapshot.rangeKm,
        charging: snapshot.charging,
        powerKw: snapshot.powerKw,
        finishAt: snapshot.finishAt,
        targetPercent: snapshot.targetPercent,
        dataAt: snapshot.dataAt,
        extras: snapshot.extras,
      ),
    );
  }
}

/// Kullanıcının kayıtlı görünüm tercihi (hepsi hassas olmayan).
class AppearanceChoice {
  const AppearanceChoice({this.modelId, this.colorId, this.lastModelId});

  final String? modelId;
  final String? colorId;

  /// Widget'a en son yazılan model (arka planda tahmin edilemezse korunur).
  final String? lastModelId;
}

/// Model: elle seçim > özetteki model adından tahmin > son yazılan > SUV.
/// Renk: tercih modelde yoksa varsayılan renk.
(CarModel, CarColorSpec) resolveAppearance(
  AppearanceChoice c, {
  String? summaryModel,
}) {
  final model =
      CarModel.fromId(c.modelId) ??
      (summaryModel != null
          ? guessCarModel([summaryModel])
          : CarModel.fromId(c.lastModelId) ?? CarModel.suv);
  return (model, model.resolveColor(c.colorId));
}
