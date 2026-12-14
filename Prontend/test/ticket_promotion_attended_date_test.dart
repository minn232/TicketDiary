import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/models/ticket_response.dart';
import 'package:ticketdiary/screen/diary_screen.dart';
import 'package:ticketdiary/services/auth_service.dart';
import 'package:ticketdiary/services/ticket_promotion_store.dart';
import 'package:ticketdiary/widgets/entry_ticket_tear_piece.dart';
import 'support/fake_api.dart';

void main() {
  testWidgets('서버 뜯기 기록으로 복원한 여러 날 공연에서 관람일을 처음 선택해도 전환을 유지한다', (tester) async {
    mockStorage();
    final navigator = initNavigation();
    var serverTicket = {
      ...ticketJson('festival', 'before_concert'),
      'concert': {
        ...concertJson('festival', date: '2020-08-01'),
        'end_date': '2020-08-03',
      },
      'torn_at': '2020-08-03T13:00:00Z',
    };
    final api = installApi((r) {
      if (r.path == '/tickets') return [serverTicket];
      if (r.path == '/tickets/festival' && r.method == 'PATCH') {
        serverTicket = {
          ...serverTicket,
          'attended_date': (r.data as Map)['attended_date'],
        };
        return serverTicket;
      }
      return sessionResponse(r);
    });
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await AuthService.instance.ensureSession();
      await DiaryScreen.preloadTickets();
    });
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const DiaryScreen()),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(EntryTicketTearPiece), findsWidgets);
    await tester.tap(find.text('공연 festival').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('2020.08.02 (일)'));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(api.requests.where((r) => r.method == 'PATCH'), hasLength(1));
    final restored = await tester.runAsync(
      () => TicketPromotionStore().restore([
        TicketWithConcert.fromJson(serverTicket),
      ], userId: 'test-user'),
    );
    expect(restored!.single.attendedDate, DateTime(2020, 8, 2));
    expect(restored.single.status, 'after_concert');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });
}
