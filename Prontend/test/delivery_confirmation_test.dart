import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/screen/diary_screen.dart';
import 'package:ticketdiary/widgets/ticket_scan_camera_screen.dart';
import 'package:ticketdiary/services/auth_service.dart';
import 'support/fake_api.dart';

void main() {
  testWidgets('배송 완료 확인: 취소와 실패 시 유지하고 성공하면 촬영 없이 수령한다', (tester) async {
    mockStorage();
    final navigator = initNavigation();
    var failDelivery = true;
    final api = installApi((r) {
      if (r.path == '/tickets') {
        return [
          {
            ...ticketJson('delivery', 'before_delivery'),
            'delivery_date': '2000-01-01',
          },
        ];
      }
      if (r.path == '/tickets/delivery/delivered') {
        if (failDelivery) {
          return ResponseBody.fromString(
            '{"detail":"수령 저장 실패"}',
            500,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ticketJson('delivery', 'before_concert');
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

    Future<void> openConfirmation() async {
      await tester.tap(find.text('배송 완료').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('배송이 완료되었습니까?'), findsOneWidget);
      expect(find.byType(TicketScanCameraScreen), findsNothing);
    }

    await openConfirmation();
    await tester.tap(find.text('아니요'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('배송이 완료되었습니까?'), findsNothing);
    expect(find.text('배송 완료'), findsWidgets);
    expect(
      api.requests.where(
        (r) => r.method == 'POST' && r.path.contains('/tickets/'),
      ),
      isEmpty,
    );

    await openConfirmation();
    await tester.tap(find.text('예'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('처리에 실패했어요'), findsOneWidget);
    expect(find.text('배송 완료'), findsWidgets);

    failDelivery = false;
    await openConfirmation();
    await tester.tap(find.text('예'));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('배송 완료'), findsNothing);
    expect(find.text('입장 티켓'), findsWidgets);
    expect(find.byType(TicketScanCameraScreen), findsNothing);
    final writes = api.requests.where(
      (r) => r.method == 'POST' && r.path.contains('/tickets/'),
    );
    expect(writes, hasLength(2));
    expect(
      writes.every((r) => r.path == '/tickets/delivery/delivered'),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });
}
