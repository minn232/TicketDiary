import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/services/api_client.dart';
import 'package:ticketdiary/services/fcm_service.dart';
import 'package:ticketdiary/widgets/diary_route.dart';
import 'package:ticketdiary/widgets/tab_nav_coordinator.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const messaging = MethodChannel('plugins.flutter.io/firebase_messaging');
  const native = MethodChannel('ticketdiary/notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FcmService service;
  late FakeApi api;
  late List<MethodCall> calls;
  late List<String> nativeCalls;
  late int permission;
  late String? apnsToken;
  late bool androidEnabled;
  Map<String, dynamic>? initialMessage;
  Completer<Map<String, dynamic>?>? pendingInitialMessage;
  Completer<Map<String, dynamic>>? pendingToken;

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    service = FcmService.forTesting();
    calls = [];
    nativeCalls = [];
    permission = 1;
    apnsToken = 'apns-test';
    androidEnabled = true;
    initialMessage = null;
    pendingInitialMessage = null;
    pendingToken = null;
    final oldToken = ApiClient.instance.authToken;
    ApiClient.instance.authToken = 'signed-in-test';
    addTearDown(() => ApiClient.instance.authToken = oldToken);
    api = installApi((_) => <String, dynamic>{});
    messenger.setMockMethodCallHandler(messaging, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'Messaging#getInitialMessage':
          if (pendingInitialMessage != null) {
            return pendingInitialMessage!.future;
          }
          return initialMessage;
        case 'Messaging#getNotificationSettings':
          return {'authorizationStatus': permission};
        case 'Messaging#requestPermission':
          permission = 1;
          return {'authorizationStatus': permission};
        case 'Messaging#getAPNSToken':
          return {'token': apnsToken};
        case 'Messaging#getToken':
          if (pendingToken != null) return pendingToken!.future;
          return {'token': 'fcm-test'};
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(native, (call) async {
      nativeCalls.add(call.method);
      if (call.method == 'enabled') return androidEnabled;
      return null;
    });
  });

  tearDown(() async {
    await service.disposeForTesting();
    messenger.setMockMethodCallHandler(messaging, null);
    messenger.setMockMethodCallHandler(native, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> emitMessage(String method) async {
    final done = Completer<void>();
    messenger.handlePlatformMessage(
      messaging.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, {
          'messageId': 'test-push',
          'notification': {'title': '공연', 'body': '내일 공연이에요.'},
          'data': <String, dynamic>{},
        }),
      ),
      (_) => done.complete(),
    );
    await done.future;
    await Future<void>.delayed(Duration.zero);
  }

  test('iOS 최초 권한 요청 후 APNs/FCM을 등록하고 전경 표시를 설정한다', () async {
    permission = -1;
    expect(FcmService.supported, isTrue);
    await service.init();
    expect(
      calls.where((c) => c.method == 'Messaging#requestPermission'),
      hasLength(1),
    );
    expect(api.requests.single.path, '/settings/fcm-token');
    expect(api.requests.single.data, {'fcm_token': 'fcm-test'});
    final options =
        calls
                .singleWhere(
                  (c) =>
                      c.method ==
                      'Messaging#setForegroundNotificationPresentationOptions',
                )
                .arguments
            as Map;
    expect(options, containsPair('alert', true));
    expect(options, containsPair('sound', true));
    expect(nativeCalls, isEmpty);
    expect(service.status.value, '휴대폰 알림이 켜져 있어요');
  });

  test('초기 알림 조회가 끝나지 않아도 권한 요청과 토큰 등록은 완료한다', () async {
    permission = -1;
    pendingInitialMessage = Completer<Map<String, dynamic>?>();
    await service.init().timeout(const Duration(seconds: 2));
    expect(
      calls.where((c) => c.method == 'Messaging#requestPermission'),
      hasLength(1),
    );
    expect(api.requests.single.path, '/settings/fcm-token');
    expect(service.status.value, '휴대폰 알림이 켜져 있어요');
    final changes = service.changes.value;
    pendingInitialMessage!.complete({
      'messageId': 'late-initial',
      'data': {'type': 'day_before', 'ticket_id': 'late-ticket'},
    });
    await Future<void>.delayed(Duration.zero);
    expect(service.changes.value, changes + 1);
  });

  test('초기 알림 조회 실패도 토큰 등록을 막지 않는다', () async {
    pendingInitialMessage = Completer<Map<String, dynamic>?>();
    await service.init();
    pendingInitialMessage!.completeError(
      PlatformException(code: 'initial-failed'),
    );
    await Future<void>.delayed(Duration.zero);
    expect(service.status.value, '휴대폰 알림이 켜져 있어요');
    expect(api.requests, hasLength(1));
  });

  test('FCM 토큰 응답이 멈추면 연결 확인을 끝내고 다음 시도에서 복구한다', () async {
    await service.disposeForTesting();
    service = FcmService.forTesting(
      requestTimeout: const Duration(milliseconds: 30),
    );
    pendingToken = Completer<Map<String, dynamic>>();
    await service.init();
    expect(service.status.value, '알림 연결을 확인하지 못했어요');
    expect(api.requests, isEmpty);
    pendingToken!.complete({'token': 'late-token'});
    pendingToken = null;
    await service.init();
    expect(service.status.value, '휴대폰 알림이 켜져 있어요');
    expect(api.requests, hasLength(1));
  });

  test('iOS 권한 거부는 재요청/토큰 등록 없이 안내하고 재허용 후 복구한다', () async {
    permission = 0;
    await service.init();
    expect(api.requests, isEmpty);
    expect(
      calls.where((c) => c.method == 'Messaging#requestPermission'),
      isEmpty,
    );
    expect(service.status.value, '휴대폰 알림이 꺼져 있어요');
    permission = 1;
    await service.init();
    expect(api.requests, hasLength(1));
    expect(service.status.value, '휴대폰 알림이 켜져 있어요');
  });

  test('iOS 임시 허용은 조용한 알림으로 등록한다', () async {
    permission = 2;
    await service.init();
    expect(api.requests, hasLength(1));
    expect(service.status.value, '조용한 알림이 켜져 있어요');
  });

  test('APNs 토큰이 없으면 FCM 요청을 미루고 준비된 후 재등록한다', () async {
    apnsToken = null;
    await service.init();
    expect(calls.where((c) => c.method == 'Messaging#getToken'), isEmpty);
    expect(api.requests, isEmpty);
    expect(service.status.value, '휴대폰 알림 연결을 기다리고 있어요');
    apnsToken = 'apns-ready';
    await service.init();
    expect(api.requests, hasLength(1));
  });

  test('세션이 없으면 서버에 토큰을 등록하지 않는다', () async {
    ApiClient.instance.authToken = null;
    await service.init();
    expect(api.requests, isEmpty);
    expect(service.status.value, '로그인 후 알림을 연결할 수 있어요');
  });

  test('iOS 전경 수신은 알림함 갱신만 하고 Android 표시를 호출하지 않는다', () async {
    await service.init();
    final changes = service.changes.value;
    await emitMessage('Messaging#onMessage');
    expect(service.changes.value, changes + 1);
    expect(nativeCalls, isEmpty);
    await service.openSystemSettings();
    expect(nativeCalls, ['settings']);
  });

  test('백그라운드 푸시 클릭은 시작 화면 준비 전에도 수신해 보관한다', () async {
    await service.init();
    final changes = service.changes.value;
    await emitMessage('Messaging#onMessageOpenedApp');
    expect(service.changes.value, changes + 1);
    expect(nativeCalls, isEmpty);
  });

  test('Android 권한/토큰 등록과 전경 네이티브 표시를 유지한다', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await service.init();
    expect(api.requests, hasLength(1));
    expect(nativeCalls, containsAll(['consumeTap', 'enabled']));
    await emitMessage('Messaging#onMessage');
    expect(nativeCalls, contains('show'));
    androidEnabled = false;
    await service.init();
    expect(api.requests, hasLength(1));
    expect(service.status.value, '휴대폰 알림이 꺼져 있어요');
  });

  testWidgets('종료 상태 푸시의 티켓 이동은 최초 화면 준비 뒤 실행한다', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    TabNavCoordinator.resetForTest();
    final nav = TabNavCoordinator.init(
      navigatorKey: navigatorKey,
      initialTab: DiaryTab.settings,
      routeBuilder: (from, to) => MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('공연 티켓')),
      ),
    );
    addTearDown(TabNavCoordinator.resetForTest);
    initialMessage = {
      'messageId': 'cold-start',
      'data': {'type': 'day_before', 'ticket_id': 'ticket-123'},
    };
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('시작 화면')),
      ),
    );
    await tester.runAsync(service.init);
    expect(nav.pendingDiaryTicketId, isNull);
    service.markNavigationReady();
    await tester.pumpAndSettle();
    expect(nav.pendingDiaryTicketId, 'ticket-123');
    expect(find.text('공연 티켓'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
