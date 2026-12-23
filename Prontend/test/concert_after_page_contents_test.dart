import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/models/page_layout.dart';
import 'package:ticketdiary/models/ticket_info.dart';
import 'package:ticketdiary/widgets/concert_after_page_contents.dart';
import 'support/fake_api.dart';

void main() {
  setUp(() {
    mockStorage();
    installApi(sessionResponse);
  });

  Future<void> showPage(WidgetTester tester, {bool photo = false}) async {
    if (photo) {
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(File('assets/icon/app_icon.png').absolute),
          tester.element(find.byType(SizedBox).first),
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConcertAfterPageContents(
            concertTitle: '테스트 공연',
            ticketInfo: TicketInfo(
              concertName: '테스트 공연',
              venueName: '테스트홀',
              concertPhotoUrls: photo
                  ? [File('assets/icon/app_icon.png').absolute.path]
                  : const [],
              pageLayout: photo
                  ? PageLayout(
                      canvasAspect: .75,
                      items: [
                        PageLayoutItem(
                          id: 'photo-1',
                          type: PageLayoutItemType.photo,
                          ref: File('assets/icon/app_icon.png').absolute.path,
                          cx: .5,
                          cy: .4,
                          w: .3,
                          photo: const PageLayoutPhoto(w: 1024, h: 1024),
                        ),
                      ],
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> flip(WidgetTester tester, {bool back = true}) async {
    final rect = tester.getRect(find.byType(ConcertAfterPageContents));
    await tester.dragFrom(
      Offset(rect.left + rect.width * (back ? .8 : .2), rect.center.dy),
      Offset(rect.width * (back ? -.55 : .55), 0),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('사진을 누르면 원본이 확대되고 사진 바깥을 누르면 닫힌다', (tester) async {
    await showPage(tester, photo: true);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(2));
    await tester.tap(
      find.descendant(
        of: find.byType(InteractiveViewer),
        matching: find.byType(Image),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('사진을 꾹 누르면 편집 모드로 들어가며 사진 확대는 열리지 않는다', (tester) async {
    await showPage(tester, photo: true);
    expect(find.text('잠금 (꾹 눌러 편집)'), findsOneWidget);
    await tester.longPress(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.text('편집 모드'), findsOneWidget);
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(800, 600), const Size(360, 640)]) {
    testWidgets('$size 페이지를 넘기면 공연 정보·타임테이블·셋리스트를 확인한다', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await showPage(tester);
      expect(find.text('공연 정보'), findsNothing);
      await flip(tester);
      for (final title in ['공연 정보', '타임테이블', '실제 셋 리스트']) {
        expect(find.text(title), findsOneWidget);
      }
      expect(
        tester.getTopLeft(find.text('공연 정보')).dx,
        lessThan(tester.getTopLeft(find.text('실제 셋 리스트')).dx),
      );
      await flip(tester, back: false);
      expect(find.text('공연 정보'), findsNothing);
      expect(find.text('잠금 (꾹 눌러 편집)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('빈 페이지 영역을 꾹 눌러도 편집 모드로 들어간다', (tester) async {
    await showPage(tester);
    await tester.longPressAt(const Offset(760, 560));
    await tester.pumpAndSettle();
    expect(find.text('편집 모드'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
