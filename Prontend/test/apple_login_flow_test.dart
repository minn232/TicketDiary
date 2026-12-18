import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/services/api_client.dart';
import 'package:ticketdiary/services/apple_login_controller.dart';
import 'package:ticketdiary/services/auth_service.dart';
import 'package:ticketdiary/widgets/first_launch_choice_sheet.dart';
import 'package:ticketdiary/widgets/member_settings_sheet.dart';
import 'support/fake_api.dart';

void main() {
  const channel = MethodChannel(
    'com.aboutyou.dart_packages.sign_in_with_apple',
  );

  testWidgets(
    'Apple 취소·서버 거절은 게스트를 보존하고 성공 시 Apple 세션과 프로필을 표시한다',
    (tester) async {
      mockStorage();
      var cancel = true;
      var reject = false;
      var signedIn = false;
      var wrongState = false;
      final api = installApi((r) {
        if (r.path == '/auth/apple/challenge') {
          return {'nonce': 'server-nonce', 'challenge': 'signed-challenge'};
        }
        if (r.path == '/auth/apple' || r.path == '/auth/apple/migrate') {
          expect(r.data['code'], 'apple-code');
          expect(r.data['challenge'], 'signed-challenge');
          expect(r.data['full_name'], '김 티켓');
          expect(r.data.containsKey('email'), isFalse);
          if (reject) {
            return ResponseBody.fromString(
              jsonEncode({'detail': 'Apple 인증 거절'}),
              401,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          signedIn = true;
          return {
            'access_token': 'apple-access',
            'refresh_token': 'apple-refresh',
            'user_id': 'apple-user',
            'role': 'apple_user',
          };
        }
        if (r.path == '/auth/me' && signedIn) {
          return {
            'id': 'apple-user',
            'nickname': '김 티켓',
            'is_guest': false,
            'role': 'apple_user',
          };
        }
        return sessionResponse(r);
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'isAvailable') return true;
            if (call.method == 'performAuthorizationRequest') {
              if (cancel) {
                throw PlatformException(
                  code: 'authorization-error/canceled',
                  message: 'cancelled',
                );
              }
              final args = (call.arguments as List).first as Map;
              expect(args['nonce'], 'server-nonce');
              return {
                'type': 'appleid',
                'userIdentifier': 'apple-sub',
                'authorizationCode': 'apple-code',
                'familyName': '김',
                'givenName': '티켓',
                'state': wrongState ? 'wrong' : args['state'],
              };
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await tester.runAsync(() => AuthService.instance.ensureSession());
      final guestId = AuthService.instance.userId;
      await tester.runAsync(
        () => expectLater(
          AppleLoginController.instance.login(migrateFromGuest: true),
          throwsA(isA<AppleLoginCancelledException>()),
        ),
      );
      expect(AuthService.instance.userId, guestId);
      expect(
        api.requests.where((r) => r.path == '/auth/apple/migrate'),
        isEmpty,
      );

      cancel = false;
      wrongState = true;
      await tester.runAsync(
        () => expectLater(
          AppleLoginController.instance.login(migrateFromGuest: true),
          throwsA(isA<ApiException>()),
        ),
      );
      expect(AuthService.instance.userId, guestId);
      wrongState = false;
      reject = true;
      await tester.runAsync(
        () => expectLater(
          AppleLoginController.instance.login(migrateFromGuest: true),
          throwsA(isA<ApiException>()),
        ),
      );
      expect(AuthService.instance.userId, guestId);
      expect(
        api.requests.where((r) => r.path == '/auth/apple/migrate').length,
        1,
      );
      expect(api.requests.where((r) => r.path == '/auth/refresh'), isEmpty);
      reject = false;
      await tester.runAsync(
        () => AppleLoginController.instance.login(migrateFromGuest: true),
      );
      expect(AuthService.instance.isGuest, isFalse);
      expect(AuthService.instance.role, 'apple_user');
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: MemberSettingsSheet())),
      );
      await tester.pumpAndSettle();
      expect(find.text('Apple 계정으로 로그인했어요'), findsOneWidget);
      expect(find.text('로그아웃'), findsOneWidget);
      expect(find.text('카카오로 로그인'), findsNothing);
      // A migrated device may no longer have a guest account to return to.
      final originalAdapter = ApiClient.instance.replaceHttpAdapter(
        FakeApi((r) {
          if (r.path == '/auth/guest') {
            return ResponseBody.fromString(
              jsonEncode({'detail': 'already upgraded'}),
              403,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return {};
        }),
      );
      var changed = 0;
      void listener() {
        changed++;
      }

      AuthService.instance.addListener(listener);
      await tester.runAsync(() => AuthService.instance.logout());
      AuthService.instance.removeListener(listener);
      ApiClient.instance.replaceHttpAdapter(originalAdapter);
      await tester.pumpAndSettle();
      expect(changed, greaterThan(0));
      expect(AuthService.instance.isLoggedIn, isFalse);
      expect(find.text('Apple로 로그인'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    '첫 실행 Apple 취소 후 재시도 성공 때만 선택을 완료한다',
    (tester) async {
      var complete = 0;
      var cancel = true;
      Completer<void>? pending;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => FirstLaunchChoiceSheet(
                    onKakaoLogin: (_) async {},
                    onComplete: () async {
                      complete++;
                    },
                    onAppleLogin: () async {
                      if (cancel) throw const AppleLoginCancelledException();
                      await pending!.future;
                    },
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apple로 로그인'));
      await tester.pumpAndSettle();
      expect(complete, 0);
      expect(find.byType(FirstLaunchChoiceSheet), findsOneWidget);
      cancel = false;
      pending = Completer<void>();
      await tester.tap(find.text('Apple로 로그인'));
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
        isNull,
      );
      pending.complete();
      await tester.pumpAndSettle();
      expect(complete, 1);
      expect(find.byType(FirstLaunchChoiceSheet), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
