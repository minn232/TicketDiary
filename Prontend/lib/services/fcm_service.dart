import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'api_client.dart';
import 'notifications_service.dart';
import '../screen/notifications_screen.dart';
import '../widgets/tab_nav_coordinator.dart';
import '../widgets/responsive_text.dart';

/// Android/iOS 푸시 등록·표시·클릭 처리.
/// 서버가 이동 정보를 보내면 상세로, 제목·본문만 보내면 알림함으로 이동한다.
class FcmService with WidgetsBindingObserver {
  FcmService._() : _requestTimeout = const Duration(seconds: 20);
  @visibleForTesting
  FcmService.forTesting({Duration requestTimeout = const Duration(seconds: 20)})
    : _requestTimeout = requestTimeout;

  final Duration _requestTimeout;
  bool _disposed = false;

  static final instance = FcmService._();
  static const _native = MethodChannel('ticketdiary/notifications');
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  static bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;
  final status = ValueNotifier<String>('알림 연결 확인 중');
  final changes = ValueNotifier<int>(0);
  bool _observing = false;
  bool _subscribed = false;
  bool _initialMessageChecked = false;
  bool _permissionRequested = false;
  bool _ready = false;
  bool _pendingOpen = false;
  Map<String, dynamic> _pendingData = const {};
  bool _opening = false;
  Future<void>? _pending;
  Timer? _retry;
  int _attempts = 0;
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  Future<void> init() {
    if (!supported) return Future.value();
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
      if (_isAndroid) {
        _native.setMethodCallHandler((call) async {
          if (call.method == 'tap') {
            final data = await _native.invokeMethod<String>('consumeTap');
            if (data != null) _queueOpen(_decode(data));
          }
        });
      }
    }
    return _pending ??= _connect().whenComplete(() => _pending = null);
  }

  Future<void> _connect() async {
    try {
      if (_isAndroid) {
        final tapped = await _native.invokeMethod<String>('consumeTap');
        if (tapped != null) _queueOpen(_decode(tapped));
      }
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp().timeout(_requestTimeout);
      }
      final messaging = FirebaseMessaging.instance;
      if (!_isAndroid) {
        await messaging
            .setForegroundNotificationPresentationOptions(
              alert: true,
              badge: true,
              sound: true,
            )
            .timeout(_requestTimeout);
      }
      if (!_subscribed) {
        _subscribed = true;
        _subscriptions.add(
          messaging.onTokenRefresh.listen(
            (_) => unawaited(registerForCurrentUser()),
            onError: (Object error) => _failed(error),
          ),
        );
        _subscriptions.add(
          FirebaseMessaging.onMessage.listen((message) async {
            changes.value++;
            // iOS 표시는 Firebase/UNUserNotificationCenter가 담당한다.
            if (!_isAndroid) return;
            final notification = message.notification;
            if (notification == null) return;
            try {
              await _native.invokeMethod<void>('show', {
                'id':
                    message.messageId ??
                    DateTime.now().microsecondsSinceEpoch.toString(),
                'title': notification.title ?? 'Ticket Diary',
                'body': notification.body ?? '',
                'data': jsonEncode(message.data),
              });
            } catch (e) {
              debugPrint('[FCM] 알림 표시 실패: $e');
            }
          }),
        );
        _subscriptions.add(
          FirebaseMessaging.onMessageOpenedApp.listen(
            (message) => _queueOpen(message.data),
          ),
        );
      }
      if (!_initialMessageChecked) {
        _initialMessageChecked = true;
        // 푸시로 시작했는지 확인하는 작업이 권한 요청/토큰 등록을 막지 않는다.
        // 늦게 도착한 초기 알림도 버리지 않고 화면 준비 후 처리한다.
        unawaited(_readInitialMessage(messaging));
      }
      var permissions = await messaging.getNotificationSettings().timeout(
        _requestTimeout,
      );
      if (!_permissionRequested &&
          (_isAndroid ||
              permissions.authorizationStatus ==
                  AuthorizationStatus.notDetermined)) {
        _setStatus('알림 권한을 확인해 주세요');
        permissions = await messaging.requestPermission();
        _permissionRequested = true;
      }
      final enabled = _isAndroid
          ? await _native.invokeMethod<bool>('enabled') ?? false
          : permissions.authorizationStatus == AuthorizationStatus.authorized ||
                permissions.authorizationStatus ==
                    AuthorizationStatus.provisional;
      if (!enabled) {
        _setStatus('휴대폰 알림이 꺼져 있어요');
        _retry?.cancel();
        return;
      }
      // APNs 등록 전에 getToken을 부르면 apns-token-not-set이 발생한다.
      if (!_isAndroid &&
          await messaging.getAPNSToken().timeout(_requestTimeout) == null) {
        _setStatus('휴대폰 알림 연결을 기다리고 있어요');
        _scheduleRetry();
        return;
      }
      if (ApiClient.instance.authToken == null) {
        _setStatus('로그인 후 알림을 연결할 수 있어요');
        _retry?.cancel();
        return;
      }
      _setStatus('휴대폰 알림을 연결하고 있어요');
      final token = await messaging.getToken().timeout(_requestTimeout);
      if (token == null) throw StateError('FCM 토큰 발급 대기');
      await ApiClient.instance.patch(
        '/settings/fcm-token',
        body: {'fcm_token': token},
      );
      _setStatus(
        permissions.authorizationStatus == AuthorizationStatus.provisional
            ? '조용한 알림이 켜져 있어요'
            : '휴대폰 알림이 켜져 있어요',
      );
      _attempts = 0;
      _retry?.cancel();
    } catch (e) {
      if (e is FirebaseException && e.plugin == 'core') {
        debugPrint('[FCM] Firebase 설정 확인 필요: ${e.code}');
        _setStatus('휴대폰 알림을 아직 사용할 수 없어요');
        _retry?.cancel();
        return;
      }
      _failed(e);
    }
  }

  Future<void> _readInitialMessage(FirebaseMessaging messaging) async {
    try {
      final initial = await messaging.getInitialMessage();
      if (!_disposed && initial != null) _queueOpen(initial.data);
    } catch (e) {
      _initialMessageChecked = false;
      debugPrint('[FCM] 초기 알림 조회 실패: $e');
    }
  }

  void _setStatus(String message) {
    if (_disposed) return;
    status.value = message;
    debugPrint('[FCM] $message');
  }

  void _failed(Object error) {
    debugPrint('[FCM] 연결 실패: $error');
    _setStatus('알림 연결을 확인하지 못했어요');
    _scheduleRetry();
  }

  void _scheduleRetry() {
    _retry?.cancel();
    if (_attempts < 5) {
      _attempts++;
      _retry = Timer(
        Duration(seconds: 15 * _attempts),
        () => unawaited(init()),
      );
    }
  }

  Future<void> registerForCurrentUser() async {
    if (!supported || !_observing) return;
    // 진행 중인 등록이 끝난 뒤 새 계정으로 재등록한다.
    await _pending;
    await init();
  }

  Future<void> openSystemSettings() async {
    if (supported) await _native.invokeMethod<void>('settings');
  }

  @visibleForTesting
  Future<void> disposeForTesting() async {
    _disposed = true;
    _retry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_isAndroid) _native.setMethodCallHandler(null);
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    status.dispose();
    changes.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _attempts = 0;
      changes.value++;
      unawaited(init());
    }
  }

  /// 첫 실행 계정 선택 및 스플래시 전환이 끝난 뒤에만 알림함 진입 허용.
  void markNavigationReady() {
    if (!supported) return;
    _ready = true;
    _openIfReady();
  }

  static Map<String, dynamic> _decode(String raw) {
    if (raw.isEmpty) return const {};
    try {
      final value = jsonDecode(raw);
      return value is Map<String, dynamic> ? value : const {};
    } catch (_) {
      return const {};
    }
  }

  void _queueOpen([Map<String, dynamic> data = const {}]) {
    _pendingOpen = true;
    _pendingData = data;
    changes.value++;
    _openIfReady();
  }

  void _openIfReady() {
    if (!_ready || !_pendingOpen || _opening) return;
    final context =
        TabNavCoordinator.maybeInstance?.navigatorKey.currentContext;
    if (context == null) return;
    _pendingOpen = false;
    final data = _pendingData;
    _pendingData = const {};
    final type = data['type'];
    if (type is String && _openFromPush(data, type)) return;
    _opening = true;
    unawaited(
      NotificationsScreen.show(
        context,
        frameScale: diaryScaleFromMediaQuery(context),
      ).whenComplete(() {
        _opening = false;
        _pendingOpen = false;
      }),
    );
  }

  /// 실패해도 무시 - 알림함에서 안 읽음으로 남을 뿐.
  Future<void> _markRead(String id) async {
    try {
      await NotificationsService().markRead(id);
      changes.value++;
    } catch (_) {}
  }

  /// 이동 정보가 없으면 호출부에서 알림함을 연다.
  bool _openFromPush(Map<String, dynamic> data, String type) {
    String? field(String key) {
      final value = data[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    final id = field('notification_id');
    if (id != null) unawaited(_markRead(id));
    final target = prepareNotificationTarget(
      type: type,
      ticketId: field('ticket_id'),
      concertId: field('concert_id'),
      title: field('title'),
    );
    if (target == null) return false;
    TabNavCoordinator.instance.openTarget(target);
    return true;
  }
}
