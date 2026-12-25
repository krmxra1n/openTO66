/// Token saklama: soyut arayüz + güvenli depolama + bellek içi (test) uygulaması.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'auth_models.dart';

abstract class TokenStore {
  /// Saklı token seti; yoksa veya bozuksa `null`.
  Future<TokenSet?> read();
  Future<void> write(TokenSet tokens);
  Future<void> clear();
}

/// Android Keystore (EncryptedSharedPreferences) / iOS Keychain destekli saklama.
class SecureTokenStore implements TokenStore {
  SecureTokenStore({
    FlutterSecureStorage? storage,
    this.storageKey = 'opento66.auth.token_set.v1',
  }) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final String storageKey;

  static const AndroidOptions _android = AndroidOptions(
    encryptedSharedPreferences: true,
  );

  /// Cihaz kilidi ilk açıldıktan sonra erişilebilir; yedeğe/yeni cihaza taşınmaz.
  static const IOSOptions _ios = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  @override
  Future<TokenSet?> read() async {
    String? raw;
    try {
      raw = await _storage.read(
        key: storageKey,
        aOptions: _android,
        iOptions: _ios,
      );
    } on PlatformException {
      // Keystore bozulması vb.: okunamayan kaydı at, oturumsuz başla.
      await _safeDelete();
      return null;
    }
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return TokenSet.fromJson(decoded);
    } on FormatException {
      // Bozuk kayıt: temizle.
      await _safeDelete();
      return null;
    }
  }

  @override
  Future<void> write(TokenSet tokens) => _storage.write(
    key: storageKey,
    value: jsonEncode(tokens.toJson()),
    aOptions: _android,
    iOptions: _ios,
  );

  @override
  Future<void> clear() =>
      _storage.delete(key: storageKey, aOptions: _android, iOptions: _ios);

  Future<void> _safeDelete() async {
    try {
      await clear();
    } on PlatformException {
      // En iyi çaba.
    }
  }
}

/// Bellek içi uygulama — testler ve önizleme içindir; kalıcı değildir.
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore([this._tokens]);

  TokenSet? _tokens;

  /// Test gözlemi için yazma/silme sayaçları.
  int writeCount = 0;
  int clearCount = 0;

  @override
  Future<TokenSet?> read() async => _tokens;

  @override
  Future<void> write(TokenSet tokens) async {
    writeCount++;
    _tokens = tokens;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _tokens = null;
  }
}
