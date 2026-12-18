import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'api_client.dart';
import 'auth_service.dart';
import 'ticket_refresh_bus.dart';

class AppleLoginCancelledException implements Exception {
  const AppleLoginCancelledException();
}

/// iOS uses Apple's native consent sheet. Android/web require a separate Service ID.
class AppleLoginController {
  AppleLoginController._();
  static final instance = AppleLoginController._();
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> login({required bool migrateFromGuest}) async {
    if (!isSupported || !await SignInWithApple.isAvailable()) {
      throw const ApiException(400, '이 기기에서는 Apple 로그인을 사용할 수 없어요.');
    }
    final auth = AuthService.instance;
    // Refresh an expired guest app session before obtaining a single-use Apple code.
    if (migrateFromGuest) await auth.refreshCurrentUser();
    final challenge = await auth.fetchAppleChallenge();
    try {
      final credential = await SignInWithApple.getAppleIDCredential(
        // The app only needs a display name. No email address is required or collected.
        scopes: [AppleIDAuthorizationScopes.fullName],
        nonce: challenge['nonce'] as String,
        state: challenge['challenge'] as String,
      );
      if (credential.state != challenge['challenge']) {
        throw const ApiException(400, 'Apple 인증 요청을 확인하지 못했어요. 다시 시도해 주세요.');
      }
      final name = [
        credential.familyName,
        credential.givenName,
      ].whereType<String>().where((part) => part.trim().isNotEmpty).join(' ');
      await auth.completeAppleLogin(
        code: credential.authorizationCode,
        challenge: challenge['challenge'] as String,
        fullName: name,
        migrateFromGuest: migrateFromGuest,
      );
      TicketRefreshBus.notify();
    } on SignInWithAppleAuthorizationException catch (error) {
      if (error.code == AuthorizationErrorCode.canceled) {
        throw const AppleLoginCancelledException();
      }
      throw const ApiException(400, 'Apple 로그인을 완료하지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
  }
}
