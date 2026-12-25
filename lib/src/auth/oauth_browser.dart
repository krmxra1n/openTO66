/// Harici tarayıcı / ASWebAuthenticationSession için ince soyutlama.
library;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../core/app_config.dart';

/// Kullanıcı giriş penceresini kapattı/iptal etti.
class AuthCancelledException implements Exception {
  const AuthCancelledException();

  @override
  String toString() => 'AuthCancelledException';
}

/// Authorize adresini açar ve geri çağrı URI'sini döndürür.
/// Testlerde sahte uygulamayla değiştirilir.
abstract class AuthBrowser {
  /// [callbackScheme] verilmezse API dosyasındaki şema kullanılır.
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme});
}

class FlutterWebAuthBrowser implements AuthBrowser {
  const FlutterWebAuthBrowser();

  @override
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme}) async {
    try {
      final result = await FlutterWebAuth2.authenticate(
        url: authorizeUrl.toString(),
        callbackUrlScheme: callbackScheme ?? OAuthConfig.callbackScheme,
      );
      return Uri.parse(result);
    } on PlatformException catch (e) {
      // flutter_web_auth_2: kullanıcı iptali 'CANCELED' koduyla gelir.
      if (e.code == 'CANCELED') throw const AuthCancelledException();
      rethrow;
    }
  }
}

/// Cihaza uygun giriş penceresini seçer.
///
/// Yeni web özellikleri kullanan giriş sayfaları iOS 15.4 öncesinde boş kalabilir
/// (eksik `structuredClone` ve CSS `@layer`). O cihazlarda sayfa, eksikleri
/// tamamlayan uygulama içi pencerede açılır (`LegacyLoginPlugin.swift`); diğer
/// herkeste sistem penceresi kullanılır.
class PlatformAuthBrowser implements AuthBrowser {
  const PlatformAuthBrowser({this.system = const FlutterWebAuthBrowser()});

  final AuthBrowser system;

  static const MethodChannel channel = MethodChannel(
    'dev.opento66/legacy_login',
  );

  @override
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme}) async {
    final scheme = callbackScheme ?? OAuthConfig.callbackScheme;
    if (!await _needsLegacyWindow()) {
      return system.authorize(authorizeUrl, callbackScheme: scheme);
    }
    try {
      final result = await channel.invokeMethod<String>('authorize', {
        'url': authorizeUrl.toString(),
        'callbackScheme': scheme,
      });
      if (result == null) throw const AuthCancelledException();
      return Uri.parse(result);
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED') throw const AuthCancelledException();
      rethrow;
    }
  }

  static Future<bool> _needsLegacyWindow() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return false;
    try {
      return await channel.invokeMethod<bool>('isNeeded') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
