/// Sunucudaki uçtan uca testin telefon uygulaması
/// (`ios/OpenTo66Watch/UITests/telefonla.sh`).
///
/// Uygulamanın kendisi gerçektir; yalnızca oturum ve araç sunucusu sahtedir ve
/// ağa hiç çıkılmaz. Araca giden klima komutları, testin okuyabilmesi için
/// Belgeler klasöründeki `komutlar.txt` dosyasına yazılır.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/main.dart' as app;
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/watch/watch_wake.dart';

/// Uydurma sunucu bilgileri (`docs/api-ornek.json`); derlerken verilir.
const _sampleApi = String.fromEnvironment('API_ORNEK');

/// Kullanıcının API dosyası eklemesinin yerine geçer.
Future<void> _addSampleApi() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final profile = ApiProfile.parse(utf8.decode(base64Decode(_sampleApi)));
  await ApiProfileStore(await SharedPreferences.getInstance()).save(profile);
}

Future<void> main() async {
  await _addSampleApi();
  await app.runOpenTo66(overrides: _fakes('ekranli'));
  // Ortak alanın adı, uygulamanın kendi klasöründeki profilden okunur; klasörün
  // gerçekten uygulamanınki olduğu burada görülür.
  final documents = await getApplicationDocumentsDirectory();
  await File('${documents.path}/uygulama-yolu.txt')
      .writeAsString(Platform.resolvedExecutable);
}

@pragma('vm:entry-point')
Future<void> watchWakeMain() async {
  await _addSampleApi();
  await runWatchWake(overrides: _fakes('ekransiz'));
}

String _token() {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': 'sentetik-kimlik'})}.x';
}

List<Override> _fakes(String engine) => [
  tokenStoreProvider.overrideWithValue(
    InMemoryTokenStore(
      TokenSet(
        accessToken: _token(),
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      ),
    ),
  ),
  apiClientProvider.overrideWithValue(
    ApiClient(
      tokenProvider: () async => 'sentetik',
      httpClient: MockClient((_) async => http.Response('', 503)),
    ),
  ),
  vinListsProvider.overrideWith(
    (ref) async => VinLists(
      ownedVins: [VinEntry(vin: 'TESTVIN0000000001', name: 'Test')],
      friendVins: const [],
    ),
  ),
  vehicleSummaryProvider.overrideWith((ref) async {
    if (ref.watch(selectedVehicleProvider) == null) {
      throw StateError('Önce bir araç seçin.');
    }
    return VehicleSummary(
      vehicleKey: 'test',
      name: 'Test',
      batteryPercent: 72,
      range: const UnitValue(value: 294, unit: 'km', raw: 294),
      insideTemp: const UnitValue(value: 18, unit: '°C', raw: 18),
      outsideTemp: const UnitValue(value: 8, unit: '°C', raw: 8),
      fetchedAt: DateTime.now(),
    );
  }),
  climateServiceProvider.overrideWithValue(_FakeClimate(engine)),
];

/// Komutu dosyaya yazar ve "araç" onu birkaç saniye sonra uygulamış görünür.
class _FakeClimate implements ClimateService {
  _FakeClimate(this._engine);

  final String _engine;

  static Future<File> _file(String name) async =>
      File('${(await getApplicationDocumentsDirectory()).path}/$name');

  @override
  Future<ClimateStatus> fetchStatus(String vin) async {
    final sent = await _file('komutlar.txt');
    final last = await sent.exists() ? (await sent.readAsLines()).last : null;
    return ClimateStatus(
      available: true,
      activate: last?.contains(' ac ') ?? false,
      temperatureC: last == null ? 21 : double.parse(last.split(' ').last),
    );
  }

  @override
  Future<void> sendCommand(String vin, bool activate, double tempC) async {
    await (await _file('komutlar.txt')).writeAsString(
      '${DateTime.now().toIso8601String()} $_engine '
      '${activate ? 'ac' : 'kapat'} ${tempC.round()}\n',
      mode: FileMode.append,
      flush: true,
    );
  }
}
