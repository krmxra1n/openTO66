/// Saat gelen kutusunun Dart yüzü (`ios/Runner/WatchInbox.swift`, Android'de
/// `WatchInbox.kt`).
///
/// Saatten mesaj gelince kapalı uygulama arka planda açılır. Mesaj, burada
/// "dinliyorum" denene kadar telefonda bekletilir; eklenti tek başına atardı.
/// iOS'ta mesaj eklentinin akışından, Android'de yalnızca [WatchInbox.messages]
/// akışından gelir. Diğer platformlarda bütün çağrılar etkisizdir.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final watchInboxProvider = Provider<WatchInbox>((ref) => WatchInbox());

class WatchInbox {
  WatchInbox({this._channel = const MethodChannel('dev.opento66/watch_inbox')});

  final MethodChannel _channel;
  final _messages = StreamController<Object?>.broadcast();

  /// Android'de saatten gelen mesajlar. [onEvent] çağrılmadan akış boştur.
  Stream<Object?> get messages => _messages.stream;

  /// [waiting]: dinleyen yokken mesaj geldi. [installed]: saat uygulaması
  /// kuruldu; o ana kadar yollanan bağlam ona ulaşmamıştır.
  void onEvent({
    required void Function() waiting,
    required void Function() installed,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'waiting') waiting();
      if (call.method == 'installed') installed();
      if (call.method == 'message') _messages.add(call.arguments);
    });
  }

  /// Teslim edilmeyi bekleyen mesaj var mı?
  Future<bool> hasMessages() async =>
      await _invoke<bool>('hasMessages') ?? false;

  /// `true`: bekleyenler ve yeni gelenler teslim edilir. `false`: bekletilir.
  Future<void> setListening(bool value) => _invoke<void>('setListening', value);

  /// Android: bağlamı saate hemen iletilecek şekilde yazar. Platformda bu yol
  /// yoksa `false`; yazma hatası [PlatformException] olarak yükselir.
  Future<bool> updateContext(Map<String, dynamic> context) async {
    try {
      await _channel.invokeMethod<void>('updateContext', context);
      return true;
    } on MissingPluginException {
      return false;
    }
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
