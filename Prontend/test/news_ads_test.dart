import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/models/news_model.dart';
import 'package:ticketdiary/services/news_ad_service.dart';
import 'package:ticketdiary/services/news_page_layout.dart';
import 'package:ticketdiary/services/news_card_identity.dart';
import 'package:ticketdiary/services/auth_service.dart';
import 'package:ticketdiary/screen/news_screen.dart';
import 'package:ticketdiary/screen/news_detail_overlay.dart';
import 'package:ticketdiary/widgets/news_ad_card.dart';
import 'package:ticketdiary/widgets/tab_nav_coordinator.dart';
import 'support/fake_api.dart';

class FakeNewsAd implements LoadedNewsAd {
  bool disposed = false;
  @override
  Widget buildView() => const ColoredBox(
    color: NewsAdCard.paper,
    child: Column(
      children: [
        Text('광고'),
        Expanded(child: Center(child: Icon(Icons.image_outlined))),
        Text('테스트 광고'),
      ],
    ),
  );
  @override
  void dispose() {
    disposed = true;
  }
}

List<NewsModel> news(int count) => [
  for (var i = 0; i < count; i++)
    NewsModel.fromFeedJson({
      'id': 'feed-$i',
      'concert_id': '$i',
      'artist_name': '넬',
      'concert': concertJson('$i'),
    }),
];
void main() {
  test('2·4장 광고 삽입 후에도 소식 순서·대상 페이지를 보존한다', () {
    final items = news(19);
    final pages = buildNewsPages(items, reserveAdSlots: true);
    expect(pages.first.map((e) => e.news), items.take(4));
    expect(pages[1].last.adPage, 1);
    expect(pages[2].every((e) => e.news != null), isTrue);
    expect(pages[3].last.adPage, 3);
    expect(
      pages.expand((p) => p).where((e) => e.news != null).map((e) => e.news),
      items,
    );
    expect(newsPageForKey(pages, newsCardKey(items[7])), 2);
    expect(
      pages.every((p) => p.isNotEmpty && p.length <= 4 && p.first.news != null),
      isTrue,
    );
  });
  test('광고 비활성화·소식 7개 미만이면 광고 자리나 빈 페이지가 없다', () {
    for (var count = 0; count < 30; count++) {
      final items = news(count);
      final plain = buildNewsPages(items, reserveAdSlots: false);
      expect(plain.length, (count / 4).ceil());
      expect(plain.expand((p) => p).every((e) => e.news != null), isTrue);
      if (count < 7) {
        expect(
          buildNewsPages(
            items,
            reserveAdSlots: true,
          ).expand((p) => p).every((e) => e.news != null),
          isTrue,
        );
      }
    }
  });
  test('중복 요청 방지와 종료 뒤 도착한 광고 폐기', () async {
    final pending = Completer<LoadedNewsAd?>();
    var calls = 0;
    final pool = NewsAdPool(
      loader: () {
        calls++;
        return pending.future;
      },
    );
    final task = pool.request(1);
    await pool.request(1);
    await pool.request(0);
    expect(calls, 1);
    pool.dispose();
    final ad = FakeNewsAd();
    pending.complete(ad);
    await task;
    expect(ad.disposed, isTrue);
  });
  test('광고 실패는 소식에 전파하지 않고 반복 요청하지 않는다', () async {
    var calls = 0;
    final pool = NewsAdPool(
      loader: () async {
        calls++;
        throw StateError('offline');
      },
    );
    await pool.request(1);
    await pool.request(1);
    expect(pool.readyPages, isEmpty);
    expect(pool.isUnavailable(1), isTrue);
    expect(calls, 1);
    pool.dispose();
  });
  for (final succeeds in [true, false]) {
    testWidgets('광고 카드 선표시 후 늦은 수신($succeeds)에도 페이지·읽음 처리 유지', (tester) async {
      mockStorage();
      final key = initNavigation();
      final api = installApi((r) {
        if (r.path == '/social/artists') {
          return {
            'artists': [
              {'artist_name': '넬'},
            ],
          };
        }
        if (r.path == '/social/feed') {
          return [
            for (var i = 0; i < 12; i++)
              {
                'id': 'feed-$i',
                'concert_id': '$i',
                'artist_name': '넬',
                'is_read': false,
                'concert': concertJson('$i'),
              },
          ];
        }
        return sessionResponse(r);
      });
      await tester.runAsync(() => AuthService.instance.ensureSession());
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final pending = Completer<LoadedNewsAd?>();
      final ad = FakeNewsAd();
      final pool = NewsAdPool(loader: () => pending.future);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          home: NewsScreen(adPool: pool),
        ),
      );
      await tester.pumpAndSettle();
      final grid = tester.widget<GridView>(find.byType(GridView).first);
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(
        delegate.mainAxisExtent,
        greaterThanOrEqualTo(NewsAdCard.minHeight),
      );
      expect(find.byType(NewsAdCard), findsNothing);
      await tester.drag(find.byType(PageView).first, const Offset(-350, 0));
      // The loading indicator animates continuously until the request completes.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(NewsAdCard), findsOneWidget);
      expect(
        tester.getSize(find.byType(NewsAdCard)).width,
        greaterThanOrEqualTo(NewsAdCard.minWidth),
      );
      expect(find.text('테스트 광고'), findsNothing);
      expect(find.text('광고를 불러오는 중이에요'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<NewsAdCard>(find.byType(NewsAdCard)).ad, isNull);
      final cardRect = tester.getRect(find.byType(NewsAdCard));
      final pageView = tester.widget<PageView>(find.byType(PageView).first);
      final pageCount = pageView.childrenDelegate.estimatedChildCount;
      final controller = pageView.controller;
      await tester.tap(find.byType(NewsAdCard));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NewsDetailOverlay), findsNothing);
      pending.complete(succeeds ? ad : null);
      await tester.pumpAndSettle();
      expect(find.text('테스트 광고'), succeeds ? findsOneWidget : findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('광고를 불러오는 중이에요'), findsNothing);
      expect(
        find.text('광고를 불러오지 못했어요'),
        succeeds ? findsNothing : findsOneWidget,
      );
      expect(tester.getRect(find.byType(NewsAdCard)), cardRect);
      final updatedPageView = tester.widget<PageView>(
        find.byType(PageView).first,
      );
      expect(updatedPageView.controller, same(controller));
      expect(updatedPageView.controller!.page, 1);
      expect(updatedPageView.childrenDelegate.estimatedChildCount, pageCount);
      final decorated = tester.widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(NewsAdCard),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(
        decorated.any(
          (w) => (w.decoration as BoxDecoration).color == NewsAdCard.paper,
        ),
        isTrue,
      );
      expect(api.requests.where((r) => r.path.endsWith('/read')), isEmpty);
      final nav = TabNavCoordinator.instance;
      nav.pendingNewsConcertId = '7';
      nav.targetRequested.value++;
      await tester.pumpAndSettle();
      expect(find.byType(NewsDetailOverlay), findsOneWidget);
      expect(
        api.requests.where((r) => r.path == '/social/feed/feed-7/read'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 12));
      if (succeeds) expect(ad.disposed, isTrue);
    });
  }
}
