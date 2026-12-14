import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketdiary/models/ticket_response.dart';
import 'package:ticketdiary/services/ticket_promotion_store.dart';

TicketWithConcert ticket({
  String id = 'ticket',
  String status = 'before_concert',
  String? date = '2020-08-01',
  String? tornAt,
}) => TicketWithConcert.fromJson({
  'id': id,
  'status': status,
  'attended_date': date,
  'torn_at': tornAt,
  'review': '소중한 기록',
  'concert_photo_urls': ['https://example.com/photo.jpg'],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TicketPromotionStore store;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = TicketPromotionStore();
  });

  Future<void> promote([String id = 'ticket', String user = 'user']) => store
      .markPromoted(userId: user, ticketId: id, date: DateTime(2020, 8, 1));

  test('저장소를 새로 만들어도 복원하고 서버 원본과 기록은 보존한다', () async {
    await promote();
    final original = ticket();
    final restored = await TicketPromotionStore().restore([
      original,
    ], userId: 'user');
    expect(restored.single.status, 'after_concert');
    expect(original.status, 'before_concert');
    expect(restored.single.review, original.review);
    expect(restored.single.concertPhotoUrls, original.concertPhotoUrls);
  });

  test('동일 티켓 ID라도 다른 계정의 이력을 사용하지 않는다', () async {
    await promote();
    expect(
      (await store.restore([ticket()], userId: 'other')).single.status,
      'before_concert',
    );
    expect(
      (await store.restore([ticket()], userId: 'user')).single.status,
      'after_concert',
    );
  });

  test('기기에 이력이 없어도 서버 뜯기 기록으로 복원한다', () async {
    final restored = await store.restore([
      ticket(tornAt: '2020-08-01T13:00:00Z'),
    ], userId: 'user');
    expect(restored.single.status, 'after_concert');
    expect(restored.single.tornAt, isNotNull);
  });

  test('전환 이력 없는 티켓, 미래 일정, 배송 전, 날짜 누락은 임의로 넘기지 않는다', () async {
    final restored = await store.restore([
      ticket(id: 'untouched'),
      ticket(id: 'future', date: '2099-08-01', tornAt: '2020-08-01T13:00:00Z'),
      ticket(
        id: 'delivery',
        status: 'before_delivery',
        tornAt: '2020-08-01T13:00:00Z',
      ),
      ticket(id: 'no-date', date: null, tornAt: '2020-08-01T13:00:00Z'),
    ], userId: 'user');
    expect(restored.map((t) => t.status), [
      'before_concert',
      'before_concert',
      'before_delivery',
      'before_concert',
    ]);
  });

  test('관람일 변경 시 옛 전환과 뜯기 기록을 반복 조회에서도 적용하지 않는다', () async {
    await promote();
    // 더 이른 과거 날짜로 수정해도 기존 뜯기 기록이 재적용되면 안 된다.
    final changed = ticket(date: '2020-07-31', tornAt: '2020-08-01T13:00:00Z');
    for (var i = 0; i < 2; i++) {
      expect(
        (await store.restore([changed], userId: 'user')).single.status,
        'before_concert',
      );
    }
    await store.markPromoted(
      userId: 'user',
      ticketId: 'ticket',
      date: DateTime(2020, 7, 31),
    );
    expect(
      (await store.restore([changed], userId: 'user')).single.status,
      'after_concert',
    );
  });

  test('날짜의 UTC 표기 여부가 달라도 같은 관람일 이력은 유지한다', () async {
    await promote();
    final sameDay = ticket(date: '2020-08-01T00:00:00Z');
    expect(
      (await store.restore([sameDay], userId: 'user')).single.status,
      'after_concert',
    );
  });

  test('서버 공연 후 확정과 삭제 시 임시 이력을 정리한다', () async {
    await promote();
    await store.restore([ticket(status: 'after_concert')], userId: 'user');
    expect(
      (await store.restore([ticket()], userId: 'user')).single.status,
      'before_concert',
    );
    await promote();
    await store.clear(userId: 'user', ticketIds: ['ticket']);
    expect(
      (await store.restore([ticket()], userId: 'user')).single.status,
      'before_concert',
    );
  });

  test('단건·캐시 조회는 다른 날짜 티켓을 유지하고 전체 목록에서만 삭제를 반영한다', () async {
    await Future.wait([promote('first'), promote('second')]);
    final first = ticket(id: 'first');
    final second = ticket(id: 'second');
    await store.restore([first], userId: 'user');
    expect(
      (await store.restore([second], userId: 'user')).single.status,
      'after_concert',
    );
    await store.restore([first], userId: 'user', prune: true);
    expect(
      (await store.restore([second], userId: 'user')).single.status,
      'before_concert',
    );
    expect(
      (await store.restore([first], userId: 'user')).single.status,
      'after_concert',
    );
  });
}
