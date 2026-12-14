import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/widgets/blog_memo_page.dart';
import 'package:ticketdiary/widgets/concert_after_page_contents.dart';
import 'package:ticketdiary/models/ticket_info.dart';
import 'package:ticketdiary/screen/settings_screen.dart';
import 'support/fake_api.dart';

void main() {
  for (final status in [429, 500]) {
    testWidgets('메모 저장 실패 $status: 작성 중인 글을 유지하고 재저장할 수 있다', (tester) async {
      mockStorage();
      var fail = true;
      final api = installApi((r) {
        if (r.method == 'GET') return {'status': 'none'};
        if (fail) {
          return ResponseBody.fromString(
            '{"detail":"저장 실패"}',
            status,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return {'status': 'pending', 'emotion': '잃어버리면 안 되는 메모'};
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openBlogMemoPage(
                  context,
                  ticketId: 'memo',
                  concertTitle: '테스트 공연',
                ),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '잃어버리면 안 되는 메모');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('메모를 저장하지 못했어요'), findsOneWidget);
      if (status == 429) {
        expect(find.textContaining('저장 요청이 많아요'), findsOneWidget);
        expect(find.text('네트워크 상태를 확인해 주세요.'), findsNothing);
      }
      await tester.tap(find.text('계속 작성'));
      await tester.pumpAndSettle();
      expect(find.byType(BlogMemoPage), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '잃어버리면 안 되는 메모',
      );
      fail = false;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BlogMemoPage), findsNothing);
      expect(api.requests.where((r) => r.method == 'POST'), hasLength(2));
      expect(
        api.requests.every((r) => r.path == '/tickets/memo/blog-draft'),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final failed in [false, true]) {
    testWidgets('공연 후 출연진 없는 상태와 조회 오류를 구분한다: $failed', (tester) async {
      mockStorage();
      installApi((r) {
        if (r.path.endsWith('/setlist')) {
          if (failed) {
            return ResponseBody.fromString(
              '{}',
              500,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return {
            'concert_id': 'concert',
            'is_user_edited': false,
            'songs': [],
            'artist_names': [],
          };
        }
        return {'status': 'none'};
      });
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 560,
              height: 700,
              child: ConcertAfterPageContents(
                concertTitle: '공연',
                ticketInfo: TicketInfo(ticketId: 'missing-artist-$failed'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(450, 350), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data?.replaceAll('\u2060', '') == '아티스트 정보 · 추가 예정',
        ),
        failed ? findsNothing : findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('알림 제공 조건이 설정 화면에 표시된다', (tester) async {
    mockStorage();
    installApi((r) => sessionResponse(r));
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('알림 받기'));
    await tester.tap(find.text('알림 받기'));
    await tester.pumpAndSettle();
    for (final text in [
      '배송일이 확인된 티켓만 알려드려요',
      '예매일이 확인된 공연만 알려드려요',
      '출연진 정보가 있는 공연만 알려드려요',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
