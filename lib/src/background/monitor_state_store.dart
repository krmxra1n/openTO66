/// [MonitorState] kalıcılığı (tekrar önleme, temel durum, son tur sonucu).
///
/// Ön plan ve arka plan izolatları aynı `shared_preferences` anahtarını
/// paylaşır; her okumadan önce diskten tazelenir (`reload`).
///
/// GÜVENLİK: Yalnızca zaman/sayı/enum saklanır (VIN, plaka, konum, token YOK).
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'monitor_engine.dart';

class MonitorStateStore {
  MonitorStateStore(this._prefs);

  static const String key = 'monitor.state';

  final SharedPreferences _prefs;

  /// Diskten tazeleyip okur; bozuk kayıtta temiz durum (temel durum yeniden alınır).
  Future<MonitorState> load() async {
    await _prefs.reload();
    final raw = _prefs.getString(key);
    if (raw == null) return const MonitorState();
    try {
      return MonitorState.fromJson(jsonDecode(raw));
    } on FormatException {
      return const MonitorState();
    }
  }

  Future<void> save(MonitorState state) =>
      _prefs.setString(key, jsonEncode(state.toJson()));

  /// Hesap değişince/çıkışta temel durum yeniden alınsın diye siler.
  Future<void> clear() => _prefs.remove(key);
}
