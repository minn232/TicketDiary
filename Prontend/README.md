# Ticket Diary 프런트엔드

TicketDiary의 Flutter 앱(Android·iOS)입니다. 프로젝트 전체 소개는 [루트 README](../README.md), 서버는 [백엔드 README](../backend/README.md)를 참고하세요.

## 실행

이 디렉터리(`Prontend`)에서 실행합니다. 최초 설정 때만 `env.example.json`을 `env.local.json`으로 복사하고 `API_BASE_URL`을 수정하세요. 기존 파일에는 덮어쓰지 않습니다.

```bash
cp env.example.json env.local.json   # 최초 1회, API_BASE_URL 수정
flutter pub get
flutter devices
flutter run -d "기기_ID" --dart-define-from-file=env.local.json
```

운영 서버 주소는 `https://ticket-diary.com/api/v1`입니다. 환경값을 넘기지 않으면 API 주소는 `http://localhost:8000/api/v1`입니다. 실제 휴대폰에서 `localhost`는 휴대폰 자신을 가리키므로, 접근 가능한 개발 서버 주소를 사용해야 합니다.

## 코드 구조

| 경로 | 역할 |
| --- | --- |
| `lib/main.dart`, `lib/main/` | 앱 초기화, 라우팅, 화면 방향 정책 |
| `lib/screen/` | 다이어리·소식·결산·설정 화면과 상세 오버레이 |
| `lib/widgets/` | 화면 구성 요소, 공통 UI, 애니메이션 |
| `lib/widgets/member_settings_sheet.dart` | 로그인·로그아웃·프로필 편집 진입 시트 |
| `lib/widgets/local_profile_editor.dart` | 계정별 기기 내 프로필 편집 |
| `lib/widgets/audio_volume_settings.dart` | 효과음·미리듣기 개별 볼륨 UI |
| `lib/services/` | API 통신, 기기 저장소, 오디오·푸시 연동 |
| `lib/models/` | API 데이터와 화면 데이터 모델 |
| `test/` | 모델·서비스·위젯 회귀 테스트 |
| `android/`, `ios/` | 플랫폼 설정과 네이티브 연동 |
| `assets/` | 폰트·이미지·효과음·지도 데이터 |

## 외부 서비스 설정

### 카카오 로그인·공유

카카오 네이티브 앱 키는 코드(`lib/services/external_share_service.dart`의 `kKakaoNativeAppKey`)와 Android `AndroidManifest.xml`의 URL 스킴에 들어 있습니다. 로그인은 웹뷰(`kakao_login_webview_screen.dart`)로 하고, 백엔드 `/auth/kakao`로 이어집니다. 새 서명 키로 빌드하면 키 해시를 카카오 개발자 콘솔에 등록해야 합니다.

### Android 푸시 알림(FCM)

앱 사용 중 알림은 Android 알림 패널에 표시하고, 백그라운드에서는 FCM SDK가 표시합니다. 두 경로는 `ticket_diary_updates` 채널을 공유합니다. 알림을 누르면 시작 화면과 최초 계정 선택이 끝난 뒤 알림함을 엽니다.

준비할 것:

1. 백엔드와 같은 Firebase 프로젝트에 Android 앱을 등록합니다(현재 applicationId는 `com.ticketdiary.app`).
2. 기존 `com.example.ticketdiary` 앱의 설정을 문자열만 바꿔 재사용하면 안 됩니다. 같은 Firebase 프로젝트 `ticketdiary-530a0`에 새 Android 앱 `com.ticketdiary.app`을 등록한 뒤, 내려받은 `google-services.json`을 `android/app/`에 둡니다. Git 제외 파일이며, 없어도 빌드는 되지만 푸시는 받지 못합니다. 서버용 서비스 계정 비밀키는 앱에 넣지 않습니다.
3. USB 디버깅을 켠 기기에서 실행하고 알림 권한을 허용합니다. Android 13 이상은 런타임 권한이 필요합니다.

실기기 확인 순서:

- 설정 화면의 알림 상태가 "휴대폰 알림이 켜져 있어요"인지 확인합니다. 권한·토큰 등록 확인일 뿐 서버 발송 성공을 보장하지는 않습니다.
- 기기 토큰(`FirebaseMessaging.instance.getToken()`)을 Firebase 콘솔 테스트 메시지 대상으로 넣어, 앱 사용 중·백그라운드·종료 상태에서 각각 알림 표시와 탭 시 알림함 열림을 확인합니다. 토큰은 공개 저장소에 올리지 않습니다.
- Firebase 콘솔 테스트 메시지는 서버 알림함에 저장되지 않아 알림함이 비어 있을 수 있습니다. 목록·읽음·삭제·티켓 이동은 실제 서버 알림으로 확인합니다.
- 토큰 발급·등록 실패는 최대 5회(15초씩 늘어나는 간격) 재시도하고, 앱에 돌아오면 다시 시도합니다.

### iOS

- 최소 지원 버전은 iOS 15입니다. UIScene 시작 시 APNs 등록/초기 알림 조회 문제를 수정한 `firebase_messaging` 16.7.1 이상(16.x)과 `firebase_core` 4.15.2 이상(4.x)을 사용합니다.
- 초기 알림 조회는 권한 요청·토큰 등록과 독립적으로 처리하며, Firebase 연결 요청이 응답하지 않으면 시간 제한 후 재시도합니다.
- AppDelegate에서 엔진 생성 전에 알림 delegate를 연결하고, APNs 토큰 환경은 실제 서명 프로파일에서 판별합니다. 개발 서명으로 설치한 Release 빌드도 Sandbox를 사용합니다.
- iOS 푸시 권한 확인, APNs 준비 후 FCM 토큰 등록, 앱 실행 중 표시, 푸시 탭 이동을 지원합니다. Firebase/APNs 외부 설정은 아래 절차로 준비해야 실제로 수신됩니다.
- Sign in with Apple 프론트 흐름과 Runner capability는 구현되어 있습니다. Bundle ID 변경에 따라 Apple Developer 설정 및 서버의 네이티브 client_id/토큰 audience를 `com.ticketdiary.app`에 맞추고 실제 로그인을 검증해야 합니다.
- `Info.plist`에는 카메라, 사진 라이브러리, 블루투스 사용 문구가 있습니다.

#### iOS 푸시 연결

1. Apple Developer Program 팀과 최종 Bundle ID를 확정합니다. 현재 Runner는 `com.ticketdiary.app`입니다. Firebase와 Apple App ID도 같은 값을 사용해야 합니다.
2. 기존 Firebase 프로젝트 `ticketdiary-530a0`에 Bundle ID `com.ticketdiary.app`인 새 iOS 앱을 등록하고, 새로 내려받은 `GoogleService-Info.plist`를 `ios/Runner/`에 둡니다. 이전 앱의 plist에서 BUNDLE_ID만 수정해 재사용하지 않습니다. **Copy Firebase Configuration** 빌드 단계가 자동으로 앱에 포함하므로 Xcode의 Copy Bundle Resources에 중복 추가하지 않습니다. Bundle ID가 다르면 빌드가 실패하며, 파일이 없으면 경고와 함께 푸시 없는 빌드가 가능합니다.
3. Apple Developer에서 APNs 인증 키를 준비하고 Firebase 프로젝트 설정 → Cloud Messaging → iOS 앱에 `.p8`, Key ID, Team ID를 등록합니다. 테스트/배포 환경에 맞는 키를 설정합니다. `.p8`이나 서버용 서비스 계정 키는 앱·저장소에 넣지 않습니다.
4. `ios/Runner.xcworkspace`를 열고 Signing & Capabilities에서 유료 개발자 Team과 서명을 확인합니다. Push Notifications, Background Modes(fetch/remote-notification), Runner.entitlements는 코드에 반영되어 있습니다. Apple App ID에도 푸시를 활성화하고 프로비저닝 프로필을 갱신해야 합니다. 개발용 entitlements의 `aps-environment`는 development이며, 배포 아카이브/내보내기 시 프로필에 맞는 production 서명이 적용됐는지 확인합니다.
5. 실제 iPhone에서 앱을 실행하고 알림을 허용합니다. APNs 등록이 늦으면 제한된 횟수로 재시도하며, 앱에 돌아오면 권한과 토큰을 다시 확인합니다. 거부한 경우 설정 화면의 알림 상태를 눌러 iOS 앱 설정에서 허용합니다.
6. Firebase 테스트 메시지로 실행 중/백그라운드/잠금 화면 수신과 탭 이동을 확인한 뒤 서버 예약 알림도 확인합니다. 제목·본문만 있는 푸시는 알림함으로, `data`에 `type`, `ticket_id`/`concert_id`가 있는 푸시는 해당 화면으로 이동합니다. `notification_id`가 있으면 읽음 처리합니다. 현재 서버 발송 코드는 제목·본문만 전송하므로 상세 이동에는 별도 서버 수정이 필요합니다.

사용 중인 `firebase_messaging`이 권한·APNs 등록·수신을 담당하며 iOS에서는 Android 전용 `show`/`enabled`/`consumeTap` 채널을 호출하지 않습니다. iOS의 `settings` 채널만 AppDelegate에서 처리합니다. 자동 delegate 연결(`FirebaseAppDelegateProxyEnabled`)은 켜 둡니다. 현재는 표시형 푸시를 지원하며, data-only 백그라운드 작업이나 앱 아이콘의 안 읽은 개수 동기화는 별도 구현 대상입니다.

기기별 체크: 권한 거부 → 설정에서 재허용, 토큰 갱신, 계정 변경, 로그아웃 후 수신 여부도 확인합니다. 서버는 아직 계정당 FCM 토큰 하나만 저장하므로 다중 기기 지원에는 서버 변경이 필요합니다.

공식 안내: [Flutter FCM 설정](https://firebase.google.com/docs/cloud-messaging/flutter/get-started), [권한·수신·클릭 처리](https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages).

## 앱 아이콘

`pubspec.yaml`의 `flutter_launcher_icons` 설정으로 만듭니다.

```bash
dart run flutter_launcher_icons
```

## 검사

```bash
flutter analyze --no-pub
flutter test --no-pub
```

빌드 산출물과 외부 SDK 소스(`build/`, `.dart_tool/`, Pods 등)는 정적 분석에서 제외합니다. 테스트는 실제 서버 푸시 발송이나 카카오 로그인을 대신하지 않으므로, 해당 기능은 설정 파일을 준비한 뒤 실기기에서 확인해야 합니다.

### 전체 라인 커버리지

```bash
python3 tool/check_coverage.py
```

`lib/`의 모든 Dart 파일을 포함해 전체 테스트를 실행하고, 폴더별 라인 커버리지를 출력합니다. 테스트가 직접 불러오지 않는 파일도 분모에 포함하기 위해 임시 import 테스트를 만들고 실행 후 제거합니다. 결과는 `coverage/lcov.info`에 저장됩니다. Android/iOS 네이티브 코드는 포함하지 않습니다.

기본 기준은 70%이며 `--minimum 75`처럼 변경할 수 있습니다. 테스트 실패, 측정에서 누락된 파일, 기준 미달 중 하나라도 있으면 명령은 실패 상태로 종료합니다. 테스트가 실패해도 보고서가 생성되면 수치는 출력하되, 실패한 테스트에서 실행된 줄도 포함됨을 표시합니다.

### Apple 로그인 (iOS)

iOS에 네이티브 Apple 로그인 버튼과 서버 인증 연결을 추가했습니다. 첫 실행 선택창과
설정 → 회원 설정에서 이용하며 게스트 기록 이전, 로그인 취소, 로그아웃과 회원탈퇴를 처리합니다.
Android의 로그인 선택지는 게스트·카카오를 유지합니다.

서버의 Apple 키 설정, DB 마이그레이션, Apple Developer capability 활성화가 먼저 필요합니다.
새 Bundle ID에 맞춘 콘솔·서버 설정과 실기기 검증 항목은 [출시용 서명 안내](RELEASE_SIGNING.md#ios-식별자-통일-후-콘솔-작업)를 참고하세요.
