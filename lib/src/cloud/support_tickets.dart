/// Destek talepleri — salt okunur liste.
///
/// API `uuid`, sayısal `id` ve kategori UUID'lerini döndürür; bunlar modele
/// ALINMAZ. Yalnızca kullanıcıya gösterilecek tür, kategori, açıklama, tarih ve
/// durum alanları tutulur.
library;

import '../core/app_config.dart';
import 'api_client.dart';

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

String? _text(Object? v, [int max = 120]) {
  final s = (v ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return null;
  return s.length > max ? '${s.substring(0, max - 1)}…' : s;
}

DateTime? _date(Object? v) =>
    v is String && v.trim().isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;

String? _name(Object? json) => _text(_map(json)?['name'], 120);

class SupportTicket {
  const SupportTicket({
    this.createdAt,
    this.closedAt,
    this.typeName,
    this.categoryName,
    this.subCategoryName,
    this.priorityName,
    this.statusCode,
    this.statusName,
    this.description,
  });

  final DateTime? createdAt;
  final DateTime? closedAt;
  final String? typeName;
  final String? categoryName;
  final String? subCategoryName;
  final String? priorityName;
  final String? statusCode;
  final String? statusName;
  final String? description;

  /// Kapalı/iptal talepler geçmiş kabul edilir; diğerleri açık sayılır.
  bool get isClosed {
    final c = statusCode?.toUpperCase();
    return c == 'CLOSED' || c == 'CANCELED' || c == 'CANCELLED';
  }

  String get statusLabel => statusName ?? supportTicketStatusLabel(statusCode);

  factory SupportTicket.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    final status = _map(j['ticketStatus']);
    return SupportTicket(
      createdAt: _date(j['createDate']),
      closedAt: _date(j['endDate']),
      typeName: _name(j['ticketType']),
      categoryName: _name(j['category']),
      subCategoryName: _name(j['subCategory']),
      priorityName: _name(j['priorityLevel']),
      statusCode: _text(status?['shortCode'], 60),
      statusName: _text(status?['name'], 80),
      description: _text(j['description'], 2000),
    );
  }
}

class SupportTickets {
  const SupportTickets({this.records = const []});

  final List<SupportTicket> records;

  int get activeCount => records.where((t) => !t.isClosed).length;
  int get closedCount => records.where((t) => t.isClosed).length;
  bool get isEmpty => records.isEmpty;

  factory SupportTickets.fromJson(Object? json) {
    if (json is! List) return const SupportTickets();
    final records = json.map(SupportTicket.fromJson).toList();
    records.sort((a, b) {
      final x = a.createdAt, y = b.createdAt;
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return y.compareTo(x);
    });
    return SupportTickets(records: List.unmodifiable(records));
  }
}

String supportTicketStatusLabel(String? code) => switch (code?.toUpperCase()) {
  'CLOSED' => 'Kapalı',
  'CANCELED' || 'CANCELLED' => 'İptal edildi',
  'OPEN' => 'Açık',
  'IN_PROGRESS' => 'İşlemde',
  null || '' => 'Durum bilinmiyor',
  _ => code!,
};

class SupportTicketsService {
  SupportTicketsService(this._api);

  final ApiClient _api;

  Future<SupportTickets> fetchAll() async {
    final payload = await _api.getJson(
      ApiHosts.support,
      ApiPaths.supportTickets,
    );
    return SupportTickets.fromJson(payload);
  }
}
