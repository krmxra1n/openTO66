/// WatchConnectivity taşıma soyutlaması ve gerçek plugin adaptörü.
///
/// Gerçek sınıf `watch_connectivity` paketini sarar; testler `WatchTransport`
/// arayüzünü uygulayan sahte bir taşıma kullanır. Plugin yoksa/desktop'ta
/// desteklenmiyorsa `WatchCapabilities(supported:false)` döner.
///
/// Android'de gelen mesaj ve bağlam yazımı `WatchInbox` üzerindendir.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:watch_connectivity/watch_connectivity.dart';

import 'watch_inbox.dart';
import 'watch_models.dart';

class WatchTransportException implements Exception {
  const WatchTransportException(this.message);
  final String message;
  @override
  String toString() => 'WatchTransportException($message)';
}

abstract interface class WatchTransport {
  Stream<WatchMessage> get messages;

  Future<WatchCapabilities> getCapabilities();
  Future<void> sendMessage(WatchMessage message);
  Future<void> updateApplicationContext(WatchMessage context);
  Future<List<WatchMessage>> receivedApplicationContexts();
  Future<void> dispose();
}

class WatchConnectivityTransport implements WatchTransport {
  WatchConnectivityTransport({
    required this._inbox,
    WatchConnectivity? connectivity,
  }) : _watch = connectivity ?? WatchConnectivity();

  final WatchConnectivity _watch;
  final WatchInbox _inbox;

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<WatchMessage> get messages {
    // Android'de eklentinin akışı hiç dinlenmez: aynı mesaj iki yoldan gelirse
    // araca iki komut gider.
    return (_android ? _inbox.messages : _watch.messageStream)
        .map(WatchMessage.tryParse)
        .where((m) => m != null)
        .cast<WatchMessage>();
  }

  @override
  Future<WatchCapabilities> getCapabilities() async {
    try {
      final supported = await _watch.isSupported;
      if (!supported) return const WatchCapabilities();
      final paired = await _watch.isPaired;
      final reachable = await _watch.isReachable;
      return WatchCapabilities(
        supported: true,
        // Eklenti başka markaların saat uygulamasını tanımaz; bağlı saat de eşlidir.
        paired: paired || (_android && reachable),
        reachable: reachable,
      );
    } on MissingPluginException {
      return const WatchCapabilities();
    } on PlatformException {
      return const WatchCapabilities();
    }
  }

  @override
  Future<void> sendMessage(WatchMessage message) async {
    try {
      await _watch.sendMessage(message.toMap());
    } on MissingPluginException {
      throw const WatchTransportException('Saat bağlantısı bu cihazda yok.');
    } on PlatformException {
      throw const WatchTransportException('Saat bağlantısı kurulamadı.');
    }
  }

  @override
  Future<void> updateApplicationContext(WatchMessage context) async {
    try {
      if (_android && await _inbox.updateContext(context.toMap())) return;
      await _watch.updateApplicationContext(context.toMap());
    } on MissingPluginException {
      throw const WatchTransportException('Saat bağlantısı bu cihazda yok.');
    } on PlatformException {
      throw const WatchTransportException('Saat bağlamı güncellenemedi.');
    }
  }

  @override
  Future<List<WatchMessage>> receivedApplicationContexts() async {
    try {
      final raw = await _watch.receivedApplicationContexts;
      final messages = <WatchMessage>[];
      for (final item in raw) {
        final message = WatchMessage.tryParse(item);
        if (message != null) messages.add(message);
      }
      return messages;
    } on MissingPluginException {
      return const <WatchMessage>[];
    } on PlatformException {
      return const <WatchMessage>[];
    }
  }

  @override
  Future<void> dispose() async {}
}
