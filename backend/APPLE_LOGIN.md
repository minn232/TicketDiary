# iOS Apple 로그인 배포 안내

구현 범위: iOS 네이티브 Apple 로그인, 신규/기존 계정 로그인, 게스트 계정 승격,
앱 세션 발급/갱신/로그아웃, 회원탈퇴 시 Apple 토큰 폐기.
Android와 웹에는 Apple 버튼을 표시하지 않으며 기존 게스트·카카오 로그인을 유지합니다.

## 1. Apple Developer 설정

1. Identifiers에서 `com.TicketDiary.TicketDiary` App ID를 선택합니다.
2. **Sign in with Apple**을 활성화하고 Primary App ID로 저장합니다.
3. Keys에서 Sign in with Apple 권한을 가진 키를 만들고 위 App ID를 연결합니다.
4. 다운로드한 `.p8`는 서버 비밀 파일로 보관합니다. 앱이나 Git에 넣지 않습니다.
   알림용 APNs 키 등록만으로는 로그인 설정이 완료되지 않습니다.
5. Xcode에서 Team `ST7PF93JTY`의 자동 서명을 갱신합니다. 배포용 프로비저닝에도
   `com.apple.developer.applesignin = [Default]`가 포함되어야 합니다.
   프로젝트의 entitlement와 capability는 이미 추가되어 있습니다.

iOS 네이티브 구현은 Service ID, 웹 콜백 URL이 필요하지 않습니다.
[플러그인 설정 문서](https://pub.dev/packages/sign_in_with_apple)

## 2. 서버 환경변수 및 DB

`backend/.env.example`의 다음 항목을 배포 환경에 설정합니다.

| 변수 | 값 |
| --- | --- |
| `APPLE_CLIENT_ID` | `com.TicketDiary.TicketDiary` |
| `APPLE_TEAM_ID` | `ST7PF93JTY` |
| `APPLE_KEY_ID` | 로그인 키의 Key ID |
| `APPLE_PRIVATE_KEY_PATH` | 서버에 마운트한 `.p8`의 절대 경로 |
| `APPLE_TOKEN_ENCRYPTION_KEY` | 한 번 생성한 Fernet 키 |

암호화 키 생성 명령:

```sh
python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
```

키는 서버 비밀 저장소에 저장하고 배포마다 새로 생성하지 않습니다. DB의 Apple refresh token은
이 키로 암호화되므로 키를 잃으면 기존 계정의 Apple 연결을 해제할 수 없습니다.
JWT 서명 키(`SECRET_KEY`)와는 별도로 관리합니다.

DB 백업 후, **새 서버 코드 실행 전에** `backend`에서 `alembic upgrade head`를 실행합니다.
새 마이그레이션은 `p7g8h9i0j1k2`입니다. `users`에 Apple ID, 암호화된 토큰,
마지막 검증 시각, 연결 해제 상태를 추가하며 `userrole`에 `apple_user`를 추가합니다.
기존 카카오·게스트 데이터는 그대로 유지됩니다. 실제 Apple 계정이 있으면 해당 마이그레이션의
다운그레이드는 계정 손상을 방지하기 위해 거부됩니다.

서버를 재시작하고 `GET /api/v1/auth/apple/challenge`가 200을 반환하는지 확인합니다.
503이면 키/경로/환경변수 및 파일 읽기 권한을 확인합니다. 응답에는 단기 nonce와 challenge만
포함되며 비밀 키는 반환하지 않습니다.

그 다음 새 iOS 앱을 배포합니다. 기존 서버는 Apple 엔드포인트를 지원하지 않으므로
앱 코드만 설치해서는 로그인할 수 없습니다.

## 3. 인증 및 데이터 처리

- 앱은 서버의 10분 유효 challenge/nonce로 Apple 인증 창을 엽니다.
- 서버가 일회용 authorization code를 Apple과 교환한 후 Apple 공개키로 ID token의
  서명, issuer, audience, 만료 시각, nonce를 검증합니다. 재사용된 코드는 Apple이 거부합니다.
- 이메일은 요청·저장하지 않습니다. 계정은 검증된 `sub`로 구분하며 카카오 계정과 자동 병합하지 않습니다.
- 이름은 표시용으로만 사용합니다. 처음 동의할 때만 제공될 수 있으며 기존 닉네임을 덮어쓰지 않습니다.
  이름이 없어도 로그인되고 앱에서 닉네임을 설정할 수 있습니다.
- 게스트의 서버 기록을 가져오면 사용자 ID를 유지합니다. 이미 가입된 Apple 계정과의 충돌은
  409로 반환하고 게스트 상태/기록을 보존합니다. 기존 계정으로 들어가려면 다시 인증하며
  ‘옮기지 않기’를 선택합니다. 자동 병합은 지원하지 않습니다.
- 로그인 시 서버가 검증을 마친 후에만 앱의 보안 저장소에 앱 세션을 저장하고 FCM 토큰을 다시 등록합니다.
- Apple 계정으로 인증된 요청과 세션 갱신 시, 마지막 검증으로부터 24시간이 지나면 Apple refresh token을
  재검증합니다. 명시적 `invalid_grant`이면 앱 refresh token을 폐기하고 FCM 토큰을 해제합니다.
  외부에서 연결을 끊은 변경은 다음 재검증 시 반영됩니다(즉시 수신하는 서버 알림은 구현하지 않았습니다).
- 탈퇴 시 Apple `/auth/revoke` 성공 후 앱 데이터 삭제를 진행합니다. 일시적인 Apple 장애에는
  오류를 표시하고 계정/암호화 토큰을 보존해 재시도할 수 있게 합니다.

[Apple 인증 검증](https://developer.apple.com/documentation/signinwithapple/verifying-a-user),
[Apple 계정 삭제 및 토큰 폐기](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple)

## 4. 출시 전 실기기 검증

- 새 Apple 계정 로그인 → 앱 재시작 → 동일한 계정/기록 유지.
- 로그아웃 후 재로그인(이름 미제공) → 기존 닉네임 유지.
- 인증 취소/네트워크 실패 → 기존 게스트 상태/기록 유지.
- 게스트 기록 옮기기 → 티켓/설정/닉네임 유지.
- 기존 Apple 계정과 충돌 → 안내 후 기존 계정으로 다시 로그인.
- 회원탈퇴 → 앱 데이터와 Apple 연결 해제 → 다시 가입 가능.
- 새 로그인 계정에서 푸시 수신 확인, 카카오·게스트 회귀 확인.
- TestFlight 배포 서명으로 로그인/탈퇴까지 확인 후 심사 제출.

로컬 자동 테스트는 Apple 응답을 모의하므로 실제 Apple 계정 동의/운영 서버 배포 검증을 대체하지 않습니다.
독립 서버 테스트는 `SECRET_KEY=<test-only-key> python -m pytest unit_tests/test_apple_auth.py`로 실행합니다.
`tests/conftest.py`의 로컬 개발 DB 초기화 픽스처를 사용하지 않습니다.
