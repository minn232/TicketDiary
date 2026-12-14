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

1. 백엔드와 같은 Firebase 프로젝트에 Android 앱을 등록합니다(현재 applicationId는 `com.example.ticketdiary`).
2. 내려받은 `google-services.json`을 `android/app/`에 둡니다. Git 제외 파일이며, 없어도 빌드는 되지만 푸시는 받지 못합니다. 서버용 서비스 계정 비밀키는 앱에 넣지 않습니다.
3. USB 디버깅을 켠 기기에서 실행하고 알림 권한을 허용합니다. Android 13 이상은 런타임 권한이 필요합니다.

실기기 확인 순서:

- 설정 화면의 알림 상태가 "휴대폰 알림이 켜져 있어요"인지 확인합니다. 권한·토큰 등록 확인일 뿐 서버 발송 성공을 보장하지는 않습니다.
- 기기 토큰(`FirebaseMessaging.instance.getToken()`)을 Firebase 콘솔 테스트 메시지 대상으로 넣어, 앱 사용 중·백그라운드·종료 상태에서 각각 알림 표시와 탭 시 알림함 열림을 확인합니다. 토큰은 공개 저장소에 올리지 않습니다.
- Firebase 콘솔 테스트 메시지는 서버 알림함에 저장되지 않아 알림함이 비어 있을 수 있습니다. 목록·읽음·삭제·티켓 이동은 실제 서버 알림으로 확인합니다.
- 토큰 발급·등록 실패는 최대 5회(15초씩 늘어나는 간격) 재시도하고, 앱에 돌아오면 다시 시도합니다.

### iOS

- iOS 푸시는 아직 설정하지 않았습니다. `GoogleService-Info.plist`와 APNs 키 등록, Push Notifications capability가 필요합니다.
- Sign in with Apple은 아직 구현하지 않았습니다. 추가하려면 Runner에 capability를 켜고 백엔드 Apple 로그인 API와 함께 붙입니다.
- `Info.plist`에는 카메라, 사진 라이브러리, 블루투스 사용 문구가 있습니다.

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
