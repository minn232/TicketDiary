import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/ticket_response.dart';

/// 서버가 공연 후로 갱신되기 전까지 유지하는, 계정별 화면 전환 이력.
/// API 응답 원본은 그대로 두고 다이어리에 표시할 복사본에만 적용한다.
class TicketPromotionStore {
  TicketPromotionStore();

  static final instance = TicketPromotionStore();
  Future<void> _pending = Future.value();

  static String _dateKey(DateTime? date) =>
      date == null ? '' : '${date.year}-${date.month}-${date.day}';

  Future<T> _update<T>(String userId, T Function(Map<String, dynamic>) change) {
    final next = _pending.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final key = 'ticket_promotions_v1_${Uri.encodeComponent(userId)}';
      final raw = prefs.getString(key);
      Map<String, dynamic> records;
      try {
        records = raw == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {
        records = <String, dynamic>{};
      }
      final result = change(records);
      final encoded = jsonEncode(records);
      if (encoded != (raw ?? '{}')) {
        final saved = records.isEmpty
            ? await prefs.remove(key)
            : await prefs.setString(key, encoded);
        if (!saved) throw StateError('공연 후 전환 이력을 저장하지 못했어요.');
      }
      return result;
    });
    // 빠른 연속 전환/조회/삭제가 서로의 저장 결과를 덮어쓰지 않게 한다.
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> markPromoted({
    required String userId,
    required String ticketId,
    required DateTime date,
  }) => _update(userId, (records) {
    records[ticketId] = {'date': _dateKey(date), 'promoted': true};
  });

  Future<void> clear({
    required String userId,
    required Iterable<String> ticketIds,
  }) => _update(userId, (records) {
    for (final id in ticketIds) {
      records.remove(id);
    }
  });

  /// prune은 서버의 전체 목록에만 사용한다. 오프라인 캐시나 단건 응답으로
  /// 아직 조회하지 않은 티켓의 이력을 삭제하지 않는다.
  Future<List<TicketWithConcert>> restore(
    List<TicketWithConcert> tickets, {
    required String userId,
    bool prune = false,
  }) => _update(userId, (records) {
    if (prune) {
      final ids = tickets.map((t) => t.id).toSet();
      records.removeWhere((id, _) => !ids.contains(id));
    }
    final now = DateTime.now();
    return tickets.map((ticket) {
      final date = ticket.attendedDate ?? ticket.concert?.startDate;
      final dateKey = _dateKey(date);
      final tornAt = ticket.tornAt?.toIso8601String();
      final rawRecord = records[ticket.id];
      final record = rawRecord is Map ? rawRecord : null;

      if (ticket.status == 'after_concert') {
        records.remove(ticket.id);
        return ticket;
      }
      if (ticket.status != 'before_concert') {
        records.remove(ticket.id);
        return ticket;
      }

      if (record != null && record['date'] != dateKey) {
        // 관람일이 변경되면 과거 전환은 무효. 서버에 남은 예전 뜯기 기록도
        // 다음 조회에서 다시 복원 근거로 쓰이지 않도록 기억한다.
        records[ticket.id] = {
          'date': dateKey,
          'promoted': false,
          'ignoredTornAt': tornAt,
        };
        return ticket;
      }
      if (date == null || date.isAfter(now)) return ticket;

      final locallyPromoted = record?['promoted'] == true;
      final validTorn =
          ticket.tornAt != null &&
          !ticket.tornAt!.isBefore(date) &&
          tornAt != record?['ignoredTornAt'];
      if (!locallyPromoted && !validTorn) return ticket;

      // 서버 뜯기 기록으로 복원한 경우도 날짜를 기억해 일정 변경을 감지한다.
      records[ticket.id] = {'date': dateKey, 'promoted': true};
      return ticket.copyWith(status: 'after_concert');
    }).toList();
  });
}
