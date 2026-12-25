import 'dart:async';

import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_transport.dart';

class FakeWatchTransport implements WatchTransport {
  FakeWatchTransport({
    this.capabilities = const WatchCapabilities(
      supported: true,
      paired: true,
      reachable: true,
    ),
  });

  WatchCapabilities capabilities;
  Object? sendError;
  Object? contextError;
  Object? capabilitiesError;
  final _messages = StreamController<WatchMessage>.broadcast(sync: true);
  final sent = <WatchMessage>[];
  final contexts = <WatchMessage>[];
  List<WatchMessage> receivedContexts = const [];
  int capabilityReads = 0;
  int disposeCalls = 0;

  @override
  Stream<WatchMessage> get messages => _messages.stream;

  @override
  Future<WatchCapabilities> getCapabilities() async {
    capabilityReads++;
    if (capabilitiesError != null) throw capabilitiesError!;
    return capabilities;
  }

  @override
  Future<void> sendMessage(WatchMessage message) async {
    if (sendError != null) throw sendError!;
    sent.add(message);
  }

  @override
  Future<void> updateApplicationContext(WatchMessage context) async {
    if (contextError != null) throw contextError!;
    contexts.add(context);
  }

  @override
  Future<List<WatchMessage>> receivedApplicationContexts() async =>
      receivedContexts;

  void emit(WatchMessage message) => _messages.add(message);

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _messages.close();
  }
}
