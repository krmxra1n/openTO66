import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';

/// Bellek içi sahte güvenli depolama (yalnızca kullanılan üç metot).
class _FakeSecureStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> data = {};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }
}

void main() {
  final tokens = TokenSet(
    accessToken: 'acc-token-123456',
    refreshToken: 'ref-token-654321',
    expiresAt: DateTime.utc(2026, 1, 1, 12),
  );

  group('InMemoryTokenStore', () {
    test('write/read/clear', () async {
      final store = InMemoryTokenStore();
      expect(await store.read(), isNull);
      await store.write(tokens);
      expect((await store.read())!.accessToken, 'acc-token-123456');
      await store.clear();
      expect(await store.read(), isNull);
    });
  });

  group('SecureTokenStore (sahte depolama ile)', () {
    test('yaz-oku gidiş dönüş tüm alanları korur', () async {
      final store = SecureTokenStore(storage: _FakeSecureStorage());
      await store.write(tokens);
      final back = await store.read();
      expect(back, isNotNull);
      expect(back!.accessToken, tokens.accessToken);
      expect(back.refreshToken, tokens.refreshToken);
      expect(back.expiresAt, tokens.expiresAt);
      expect(back.tokenType, 'Bearer');
    });

    test('refresh token ve exp olmadan da saklanır', () async {
      final store = SecureTokenStore(storage: _FakeSecureStorage());
      await store.write(const TokenSet(accessToken: 'a'));
      final back = await store.read();
      expect(back!.refreshToken, isNull);
      expect(back.expiresAt, isNull);
    });

    test('kayıt yoksa null', () async {
      final store = SecureTokenStore(storage: _FakeSecureStorage());
      expect(await store.read(), isNull);
    });

    test('clear siler', () async {
      final fake = _FakeSecureStorage();
      final store = SecureTokenStore(storage: fake);
      await store.write(tokens);
      await store.clear();
      expect(fake.data, isEmpty);
      expect(await store.read(), isNull);
    });

    test('bozuk JSON -> null ve kayıt temizlenir', () async {
      final fake = _FakeSecureStorage();
      final store = SecureTokenStore(storage: fake, storageKey: 'k');
      fake.data['k'] = '{bozuk';
      expect(await store.read(), isNull);
      expect(fake.data, isEmpty);
    });

    test('accessToken eksik JSON -> null ve temizlenir', () async {
      final fake = _FakeSecureStorage();
      final store = SecureTokenStore(storage: fake, storageKey: 'k');
      fake.data['k'] = '{"refreshToken":"x"}';
      expect(await store.read(), isNull);
      expect(fake.data, isEmpty);
    });
  });

  group('TokenSet', () {
    test('toString token sızdırmaz', () {
      final s = tokens.toString();
      expect(s, isNot(contains(tokens.accessToken)));
      expect(s, isNot(contains(tokens.refreshToken!)));
    });

    test('needsRefresh / isExpired', () {
      final now = DateTime.utc(2026, 1, 1, 12);
      const ahead = Duration(seconds: 60);
      TokenSet at(Duration d) =>
          TokenSet(accessToken: 'a', expiresAt: now.add(d));
      expect(at(const Duration(minutes: 5)).needsRefresh(now, ahead), isFalse);
      expect(at(const Duration(seconds: 30)).needsRefresh(now, ahead), isTrue);
      expect(at(const Duration(seconds: 30)).isExpired(now), isFalse);
      expect(at(const Duration(seconds: -1)).isExpired(now), isTrue);
      expect(
        const TokenSet(accessToken: 'a').needsRefresh(now, ahead),
        isFalse,
      );
    });
  });
}
