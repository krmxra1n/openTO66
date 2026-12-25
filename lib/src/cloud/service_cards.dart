/// Servis kartları / iş emirleri (`GET serviceCards/{VIN}`).
///
/// Gizlilik: VIN, plaka, model gibi kimlik alanları modele alınmaz; yalnızca
/// kullanıcıya gösterilecek servis akışı ve işlem açıklamaları tutulur.
library;

import '../core/app_config.dart';
import 'api_client.dart';

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

int? _int(Object? v) {
  if (v is num && v.isFinite) return v.round();
  return int.tryParse(v?.toString().trim() ?? '');
}

String? _text(Object? v, [int max = 240]) {
  final s = (v ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return null;
  return s.length > max ? '${s.substring(0, max - 1)}…' : s;
}

DateTime? _date(Object? v) =>
    v is String && v.trim().isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;

/// Tek servis talebi/işlem satırı.
class ServiceRequest {
  const ServiceRequest({required this.description, this.completed = false});

  final String? description;
  final bool completed;

  factory ServiceRequest.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    return ServiceRequest(
      description: _text(j['description']),
      completed: j['isCompleted'] == true,
    );
  }
}

/// Bir iş emri / servis kartı. `workOrderId` bilinçli olarak tutulmaz.
class ServiceRecord {
  const ServiceRecord({
    this.processType,
    this.status,
    this.currentStatus,
    this.statusUpdatedAt,
    this.offeredRequestProgress,
    this.completedOfferedReqCount,
    this.totalOfferedReqCount,
    this.offeredRequests = const [],
  });

  final String? processType;
  final String? status;
  final String? currentStatus;
  final DateTime? statusUpdatedAt;
  final String? offeredRequestProgress;
  final int? completedOfferedReqCount;
  final int? totalOfferedReqCount;
  final List<ServiceRequest> offeredRequests;

  bool get isCompleted =>
      status?.toUpperCase() == 'DELIVERED' ||
      currentStatus?.toUpperCase() == 'DONE';

  factory ServiceRecord.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    final rawRequests = j['offeredRequests'];
    return ServiceRecord(
      processType: _text(j['processType'], 80),
      status: _text(j['status'], 80),
      currentStatus: _text(j['currentStatus'], 80),
      statusUpdatedAt: _date(j['statusUpdatedAt']),
      offeredRequestProgress: _text(j['offeredRequestProgress'], 40),
      completedOfferedReqCount: _int(j['completedOfferedReqCount']),
      totalOfferedReqCount: _int(j['totalOfferedReqCount']),
      offeredRequests: rawRequests is List
          ? List.unmodifiable(rawRequests.map(ServiceRequest.fromJson))
          : const [],
    );
  }
}

class ServiceCards {
  const ServiceCards({this.lastUpdatedAt, this.records = const []});

  final DateTime? lastUpdatedAt;
  final List<ServiceRecord> records;

  int get activeCount => records.where((r) => !r.isCompleted).length;
  int get completedCount => records.where((r) => r.isCompleted).length;

  bool get isEmpty => records.isEmpty;

  factory ServiceCards.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    final raw = j['datas'];
    final records = raw is List
        ? raw.map(ServiceRecord.fromJson).toList()
        : <ServiceRecord>[];
    records.sort((a, b) {
      final x = a.statusUpdatedAt, y = b.statusUpdatedAt;
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return y.compareTo(x);
    });
    return ServiceCards(
      lastUpdatedAt: _date(j['lastUpdatedDate']),
      records: List.unmodifiable(records),
    );
  }
}

/// Servis akışındaki ana durum kodu → sade Türkçe etiket.
String serviceStatusLabel(String? code) {
  return switch (code?.toUpperCase()) {
    'WORK_ORDER_OPENED' => 'İş emri açıldı',
    'IN_WORKSHOP' => 'Serviste',
    'WAITING_FOR_DELIVERY' => 'Teslimata hazır',
    'DELIVERED' => 'Teslim edildi',
    'DONE' => 'Tamamlandı',
    null || '' => 'Durum bilinmiyor',
    _ => code!,
  };
}

/// `GET serviceCards/{VIN}` — yalnızca salt okunur.
class ServiceCardsService {
  ServiceCardsService(this._api);

  final ApiClient _api;

  static String path(String vin) {
    if (vin.trim().isEmpty) throw ArgumentError('VIN gerekli.');
    return '${ApiPaths.serviceCardsBase}/${Uri.encodeComponent(vin)}';
  }

  Future<ServiceCards> fetch(String vin) async {
    final payload = await _api.getJson(ApiHosts.vehicle, path(vin));
    return ServiceCards.fromJson(payload);
  }
}
