/// İklim gRPC istemcisi (HTTP/2, package:http2).
///
/// `ApiHosts.climateHost:climatePort` — `climateStatus` (server-streaming; ilk
/// mesaj yeterli) ve `climateCommand`. Belge: docs/BULUT.md.
///
/// GÜVENLİK:
///  - Komut yazma yolu `FeatureFlags.climateCommand` AÇIK değilse [StateError]
///    atar; sıcaklık 16–30 °C dışında reddedilir.
///  - Otomatik yeniden deneme YOKTUR.
///  - Token/VIN hata mesajlarına ve loglara yazılmaz.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http2/transport.dart';

import '../core/app_config.dart';
import '../core/feature_flags.dart';
import 'api_client.dart';
import 'climate_proto.dart';
import 'models.dart';

/// Hata kodları: CLIMATE_TIMEOUT, CLIMATE_UNAVAILABLE, CLIMATE_INVALID_RESPONSE,
/// INVALID_TEMPERATURE, INVALID_VIN, `CLIMATE_GRPC_n`.
class ClimateException implements Exception {
  const ClimateException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ClimateException($code): $message';
}

/// HTTP/2 bağlantısı açan fonksiyon (testte sahte bağlantı enjekte edilebilir).
typedef ClimateConnector = Future<ClientTransportConnection> Function(
  String host,
  int port,
);

Future<ClientTransportConnection> _defaultConnector(
  String host,
  int port,
) async {
  final socket = await SecureSocket.connect(
    host,
    port,
    supportedProtocols: const ['h2'],
  );
  if (socket.selectedProtocol != 'h2') {
    socket.destroy();
    throw const ClimateException(
      'CLIMATE_UNAVAILABLE',
      'İklim servisi HTTP/2 sunmuyor.',
    );
  }
  return ClientTransportConnection.viaSocket(socket);
}

class _Session {
  ClientTransportConnection? connection;
  ClientTransportStream? stream;
}

class ClimateGrpcClient {
  ClimateGrpcClient({
    required this._tokenProvider,
    required this._readFlags,
    this.timeout = const Duration(seconds: 8),
    ClimateConnector? connector,
  }) : _connector = connector ?? _defaultConnector;

  final AccessTokenProvider _tokenProvider;
  final FeatureFlags Function() _readFlags;
  final ClimateConnector _connector;
  String get _host => ApiHosts.climateHost;
  int get _port => ApiHosts.climatePort;
  final Duration timeout;

  /// `climateStatus` — ilk durum mesajı yeterli (salt okunur).
  Future<ClimateStatus> getStatus(String vin) async {
    _requireVin(vin);
    final messages = await _call(
      path: ApiPaths.grpcGetClimate,
      payload: encodeGetClimateControlRequest(vin),
      firstMessageOnly: true,
      requireMessage: true,
    );
    try {
      return decodeClimateStatus(messages.first);
    } on ClimateProtoException {
      throw const ClimateException(
        'CLIMATE_INVALID_RESPONSE',
        'İklim yanıtı çözümlenemedi.',
      );
    }
  }

  /// `climateCommand` — YAZMA. Bayrak kapalıysa [StateError].
  Future<void> sendCommand({
    required String vin,
    required bool activate,
    required double temperatureC,
  }) async {
    if (!_readFlags().climateCommand) {
      throw StateError(
        'İklim komutu kapalı: "climateCommand" özellik bayrağı açık olmalı '
        've komut ayrıca kullanıcı tarafından onaylanmalıdır.',
      );
    }
    _requireVin(vin);
    if (!temperatureC.isFinite ||
        temperatureC < RouteShareConfig.minTempC ||
        temperatureC > RouteShareConfig.maxTempC) {
      throw const ClimateException(
        'INVALID_TEMPERATURE',
        'Sıcaklık 16–30 °C arasında olmalıdır.',
      );
    }
    await _call(
      path: ApiPaths.grpcSendClimate,
      payload: encodeClimateControlCommandRequest(
        vin: vin,
        activate: activate,
        temperatureC: temperatureC,
      ),
      firstMessageOnly: false,
      requireMessage: false,
    );
  }

  void _requireVin(String vin) {
    if (vin.trim().isEmpty) {
      throw const ClimateException('INVALID_VIN', 'Araç bilgisi eksik.');
    }
  }

  Future<List<Uint8List>> _call({
    required String path,
    required Uint8List payload,
    required bool firstMessageOnly,
    required bool requireMessage,
  }) async {
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw const ApiAuthException('Oturum bulunamadı. Giriş yapın.');
    }
    final session = _Session();
    try {
      return await _run(
        session: session,
        token: token,
        path: path,
        payload: payload,
        firstMessageOnly: firstMessageOnly,
        requireMessage: requireMessage,
      ).timeout(timeout);
    } on TimeoutException {
      throw const ClimateException(
        'CLIMATE_TIMEOUT',
        'İklim servisi zaman aşımına uğradı.',
      );
    } on ClimateException {
      rethrow;
    } on ApiException {
      rethrow;
    } on ClimateProtoException {
      throw const ClimateException(
        'CLIMATE_INVALID_RESPONSE',
        'İklim yanıtı çözümlenemedi.',
      );
    } catch (_) {
      // SocketException / TLS / http2 taşıma hataları; ayrıntı sızdırılmaz.
      throw const ClimateException(
        'CLIMATE_UNAVAILABLE',
        'İklim servisine bağlanılamadı.',
      );
    } finally {
      try {
        session.stream?.terminate();
      } catch (_) {}
      try {
        await session.connection?.terminate();
      } catch (_) {}
    }
  }

  Future<List<Uint8List>> _run({
    required _Session session,
    required String token,
    required String path,
    required Uint8List payload,
    required bool firstMessageOnly,
    required bool requireMessage,
  }) async {
    final connection = await _connector(_host, _port);
    session.connection = connection;

    final stream = connection.makeRequest([
      Header.ascii(':method', 'POST'),
      Header.ascii(':scheme', 'https'),
      Header.ascii(':path', path),
      Header.ascii(':authority', '$_host:$_port'),
      Header.ascii('content-type', 'application/grpc'),
      Header.ascii('te', 'trailers'),
      Header.ascii('authorization', 'Bearer $token'),
      Header.ascii('grpc-accept-encoding', 'identity'),
      Header.ascii('user-agent', 'opento66/0.1 (own-vehicle)'),
    ]);
    session.stream = stream;
    stream.sendData(grpcFrame(payload), endStream: true);

    final decoder = GrpcFrameDecoder();
    final messages = <Uint8List>[];
    int? httpStatus;
    int? grpcStatus;
    String? grpcMessage;

    await for (final m in stream.incomingMessages) {
      if (m is HeadersStreamMessage) {
        for (final h in m.headers) {
          final name = ascii.decode(h.name, allowInvalid: true);
          if (name == ':status') {
            httpStatus = int.tryParse(
              utf8.decode(h.value, allowMalformed: true),
            );
          } else if (name == 'grpc-status') {
            grpcStatus = int.tryParse(
              utf8.decode(h.value, allowMalformed: true),
            );
          } else if (name == 'grpc-message') {
            grpcMessage = _decodeGrpcMessage(h.value);
          }
        }
      } else if (m is DataStreamMessage) {
        messages.addAll(decoder.add(m.bytes));
        // Server-streaming: ilk durum mesajı yeterli.
        if (firstMessageOnly && messages.isNotEmpty) break;
      }
    }

    final detail = grpcMessage == null || grpcMessage.isEmpty
        ? ''
        : ': $grpcMessage';
    // 401 / UNAUTHENTICATED(16): oturum geçersiz.
    if (httpStatus == 401 || grpcStatus == 16) {
      throw ApiAuthException(
        'Araç servisi oturumu reddetti (HTTP ${httpStatus ?? '-'}, '
        'gRPC ${grpcStatus ?? '-'}$detail). Yeniden giriş yapın.',
      );
    }
    // 403 / PERMISSION_DENIED(7): oturum geçerli ama bu işlem için izin yok.
    if (httpStatus == 403 || grpcStatus == 7) {
      throw ClimateException(
        'CLIMATE_PERMISSION_DENIED',
        'Araç servisi bu işleme izin vermedi (HTTP ${httpStatus ?? '-'}, '
            'gRPC ${grpcStatus ?? '-'}$detail).',
      );
    }
    if (httpStatus != null && httpStatus != 200) {
      throw ClimateException(
        'CLIMATE_UNAVAILABLE',
        'İklim servisi beklenmeyen bir HTTP durumu döndürdü ($httpStatus).',
      );
    }
    if (grpcStatus != null && grpcStatus != 0 && messages.isEmpty) {
      final detail = grpcMessage == null || grpcMessage.isEmpty
          ? ''
          : ': $grpcMessage';
      throw ClimateException(
        'CLIMATE_GRPC_$grpcStatus',
        'İklim servisi hata döndürdü (gRPC $grpcStatus$detail).',
      );
    }
    if (requireMessage && messages.isEmpty) {
      throw const ClimateException(
        'CLIMATE_UNAVAILABLE',
        'İklim servisinden yanıt alınamadı.',
      );
    }
    return messages;
  }
}

/// `grpc-message` başlığını çözer (yüzde kodlu UTF-8). VIN'e benzeyen
/// diziler ve uzun token benzeri parçalar maskelenir; en fazla 160 karakter.
String _decodeGrpcMessage(List<int> raw) {
  var text = utf8.decode(raw, allowMalformed: true);
  try {
    text = Uri.decodeComponent(text);
  } catch (_) {}
  text = text
      .replaceAll(RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b'), '<VIN>')
      .replaceAll(RegExp(r'eyJ[A-Za-z0-9._-]+'), '<TOKEN>');
  return text.length > 160 ? '${text.substring(0, 160)}…' : text;
}
