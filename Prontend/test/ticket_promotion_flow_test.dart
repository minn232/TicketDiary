import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketdiary/screen/diary_screen.dart';
import 'package:ticketdiary/services/auth_service.dart';
import 'package:ticketdiary/services/ticket_refresh_bus.dart';
import 'package:ticketdiary/widgets/entry_ticket_tear_piece.dart';
import 'package:ticketdiary/widgets/sparkle_highlight.dart';
import 'support/fake_api.dart';

void main() {
  testWidgets('공연 후로 전환한 뒤 서버가 공연 전을 다시 반환해도 화면을 유지한다', (tester) async {
    mockStorage();
    final navigator = initNavigation();
    final api = installApi(
      (r) => r.path == '/tickets'
          ? [
              {
                ...ticketJson('past', 'before_concert'),
                'attended_date': '2020-08-01',
              },
            ]
          : sessionResponse(r),
    );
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
    expect(find.byType(EntryTicketTearPiece), findsNothing);
    expect(find.byType(SparkleHighlight), findsWidgets);
    await tester.tap(
      find.byKey(const ValueKey(TicketStatus.beforeConcert)).first,
    );
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ticket_promotions_v1_test-user'), contains('past'));
    expect(find.byType(EntryTicketTearPiece), findsWidgets);

    final loads = api.requests.where((r) => r.path == '/tickets').length;
    TicketRefreshBus.notify();
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(seconds: 2));
    expect(
      api.requests.where((r) => r.path == '/tickets').length,
      greaterThan(loads),
    );
    expect(find.byType(EntryTicketTearPiece), findsWidgets);
    expect(api.requests.where((r) => r.method == 'PATCH'), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });
}
