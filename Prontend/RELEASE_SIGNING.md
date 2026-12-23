# 출시용 서명

서명 준비와 스토어 등록은 별개다. 이 문서의 명령은 로컬 파일만 생성하며 업로드하지 않는다. 백엔드 코드는 수정하지 않는다.

## 1.0.0 출시 준비 검증 — 2026-12-23

- 앱 버전은 `1.0.0+1`을 유지하며, README에는 **출시 준비 중**으로 표시한다. 실제 기기 최종 검증 및 스토어 제출 전 상태다.
- 로컬 `env.local.json`과 `ads.production.local.json`을 운영 API 및 사용자 발급 광고 ID로 복원했다. 두 파일과 Firebase 설정·서명 키는 Git 제외 상태를 유지한다.
- 결산 화면의 소식 갱신 콜백에서 `setState`가 Future를 반환하던 오류를 수정했다.
- 앱 화면이 제거되면 페이지 전환용 미리 캡처 타이머를 취소하고 이미지 캐시를 해제하도록 보완했다.
- 공연 후 사진을 눌러 원본을 확대하고 여백을 눌러 닫는 동작을 복원했다. 편집 모드·공유 이미지 생성 중에는 확대 화면을 열지 않는다.
- 기존 테스트의 초기화 누락과 이전 UI 기준을 수정했다. 연령 확인·게스트 설정, 하트 아이콘, 페이지 앞뒷면 전환, 드래그 삭제, 고정 공연 정보와 독립 스크롤, 이미지 로딩을 현재 동작에 맞게 검증한다.
- `flutter pub get` 성공. `flutter test --no-pub --reporter expanded`: **406개 통과, 실패 0개, 건너뜀 1개**. 건너뛴 항목은 출력 경로를 지정해야 실행되는 레이아웃 이미지 생성 도구 테스트다.
- 광고 설정 Python 테스트 **7개 통과**, Android·iOS 광고 설정 `--check` 통과.
- 수정 후 Android Release AAB 및 iOS App Store IPA 빌드 성공. 두 산출물의 `com.ticketdiary.app`, 신규 Firebase 앱 설정, 플랫폼별 운영 AdMob 앱·광고 단위 ID를 확인했다. AAB 업로드 인증서 검증과 IPA Apple Distribution 서명 검증을 통과했으며, IPA의 APNs `production`, Apple 로그인 권한 및 Firebase plist 원본 일치를 확인했다.
- `flutter analyze --no-pub`: 기존 warning 3개와 info 1개로 종료 코드 1. `_showDebugAddTestTicketFlow`, `_setBlogDraft`, `_drop` 미사용 및 `summary_date_picker.dart`의 불필요한 import이며, 새 분석 오류는 없다.
- 자동 테스트는 실제 카카오·Apple 인증, FCM 서버 발송·기기 수신, AdMob 송출을 대신하지 않는다. `app-ads.txt` 서버 게시, 콘솔 연결, 실제 기기 확인 및 개인정보·계정 삭제 준비가 남아 있다.

## Android

- 현재 패키지명 및 namespace: `com.ticketdiary.app`. 사용자 요청으로 이전 `com.example.ticketdiary`에서 변경했다. Android Kotlin 파일 4개의 package 선언과 디렉터리도 함께 변경했다. iOS 식별자는 유지한다.
- **공식 Firebase 설정 교체 완료**: 사용자가 내려받은 `Downloads/google-services.json`을 원본 그대로 적용했다. 프로젝트는 `ticketdiary-530a0`이며 기존·신규 Android client 두 항목을 모두 보존했다. Google Services 플러그인은 applicationId와 일치하는 `com.ticketdiary.app` client를 선택한다.
- Release는 `android/key.properties`의 업로드 키로 서명한다. Debug는 기존 개발용 키를 사용한다. Release 키 설정이 없으면 빌드가 실패하며 디버그 키로 대체하지 않는다.
- 새로 생성한 키는 최초 출시를 위한 로컬 업로드 키다. 이미 Play에 올린 앱이 있다면 기존 등록 업로드 인증서와 대조해야 하며, 기존 키를 임의 교체하면 안 된다.

| 파일 | 용도 |
|---|---|
| `android/upload-keystore.jks` | 비공개 업로드 키. Git 제외, 소유자만 읽고 쓰기 가능 |
| `android/key.properties` | 키 경로·별칭·비밀번호. Git 제외, 소유자만 읽고 쓰기 가능 |
| `android/key.properties.example` | 새 개발 환경의 설정 형식 |
| `android/upload-certificate.pem` | 공개 인증서. 인증서 등록/비교용이며 비밀키가 아님 |

키 별칭: `upload`. RSA 3072비트, 유효기간 10,000일. 비밀번호는 채팅·문서에 기록하지 않고 로컬 `key.properties`에만 저장한다. keystore와 비밀번호를 암호화된 별도 저장소에 백업한다. `flutter clean`은 이 파일들을 삭제하지 않는다. 다른 컴퓨터에서는 기존 키와 설정을 복원하고 새 키를 생성하지 않는다. `storeFile` 상대 경로는 `android/` 기준이다.

공개 인증서 지문:

```text
SHA-1: 62:50:88:08:B1:BD:A9:40:BA:8E:C0:A0:CC:BD:2F:19:E6:15:7C:8F
SHA-256: 2D:0F:5E:DF:B4:7A:37:23:8E:83:FE:72:4A:C2:C4:35:9A:01:A5:A7:41:90:33:17:04:22:2F:F2:F4:92:49:72
카카오 키 해시: YlCICLG9qUC6jsCgzL0vGeYVfI8=
```

직접 설치하는 Release APK에는 이 인증서가 사용된다. Play에서 배포하는 앱은 Play App Signing의 **앱 서명 인증서**로 서명되므로 위 업로드 인증서와 다를 수 있다. Play Console의 앱 무결성/앱 서명 화면에서 앱 서명 SHA-1·SHA-256을 확인해 Firebase에 등록하고, 해당 인증서의 카카오 키 해시도 카카오 개발자 콘솔에 추가한다. 직접 설치 Release APK도 테스트한다면 위 업로드 키의 지문·해시도 추가한다. 기존 개발용 지문은 삭제하지 않는다.

디버그 앱과 새 키로 서명한 APK는 서로 덮어쓸 수 없다. 기존 앱 삭제가 필요할 수 있으며 삭제 시 로컬 데이터가 사라지므로 먼저 데이터를 확인한다. 이번 작업에서는 기기 앱을 삭제하거나 재설치하지 않는다.

`Prontend`에서 운영 광고 AAB 생성:

```sh
flutter pub get
python3 scripts/configure_ads.py --platform android
flutter build appbundle --release \
  --dart-define-from-file=build/admob/android/defines.json
```

결과: `build/app/outputs/bundle/release/app-release.aab`. 패키지명 및 스토어 연결 준비가 끝난 후 제출한다.

### 패키지명 변경 후 콘솔 작업

1. **등록 완료(사용자 진행)**: [기존 Firebase 프로젝트](https://console.firebase.google.com/project/ticketdiary-530a0/settings/general)에 Android 앱 `com.ticketdiary.app` 등록. 기존 프로젝트와 이전 Android 앱은 유지한다.
2. **설정 교체·검증 완료**: 새 `google-services.json`을 원본 그대로 적용했다. client package `com.ticketdiary.app`, project ID `ticketdiary-530a0` 및 최종 APK/AAB의 신규 Firebase 앱 ID 일치 확인. JSON의 이전 client도 유지했다.
3. Firebase에 필요한 서명 지문을 등록한다. 위 업로드 인증서는 직접 설치 Release 테스트용이며, Play 배포에는 Play 앱 서명 인증서의 SHA 지문도 등록한다.
4. Kakao Developers의 기존 TicketDiary 앱 → 앱 → 플랫폼 키 → 사용 중인 네이티브 앱 키에서 Android 패키지명 `com.ticketdiary.app`을 등록하고 필요한 키 해시를 추가한다. 기존 앱 키와 로그인 redirect URI는 유지한다. Play 배포용 키 해시는 Play 앱 서명 인증서 기준으로 추가한다. 카카오톡 공유·앱으로 돌아오기까지 검증한다.
5. Play Console에 새 패키지명 기준으로 등록하고, 스토어 공개 후 AdMob Android 앱을 해당 스토어 앱에 연결한다. AdMob 앱 ID/광고 단위 ID 자체는 이번 변경에서 유지했다.
6. 위 Android 빌드 명령을 다시 실행하고 새 패키지명·서명·FCM 설정을 검사한다. 로그인 후 새 FCM 토큰의 서버 등록과 실제 알림 수신을 확인한다.

같은 Firebase 프로젝트를 유지하므로 패키지명 변경만을 위해 서버 서비스 계정 키를 새로 만들 필요는 없다. 서버에 패키지명 허용 목록이 있는 경우 담당자 확인이 필요하다. 백엔드 코드는 이번 변경 범위가 아니다. 새 패키지의 앱은 기존 설치 앱과 별개로 설치되며 이전 앱의 로컬 데이터/권한은 자동 이전되지 않는다. 이번 작업은 기기 설치나 기존 앱 삭제를 하지 않는다.

내부 테스트용은 별도로 빌드하며 Google 테스트 광고를 강제한다(동일 출력 파일을 덮어씀).

```sh
flutter build appbundle --release \
  --dart-define-from-file=build/admob/android/defines.json \
  --dart-define=NEWS_ADS_TEST=true
```

## iOS

- Bundle Identifier: `com.ticketdiary.app`으로 Android와 통일. RunnerTests는 `com.ticketdiary.app.RunnerTests`이며 Debug/Profile/Release 모두 변경했다.
- Team: `ST7PF93JTY` 유지.
- Runner의 Debug/Profile/Release에 자동 서명을 명시했다.
- `ios/ExportOptions-AppStore.plist`: `app-store-connect`, 자동 서명, 로컬 `export`, 대상 Bundle ID `com.ticketdiary.app`. 업로드 및 자동 빌드 번호 변경은 하지 않는다.
- 개발용 `Runner.entitlements`의 APNs 환경은 그대로 유지한다. 배포 export 시 프로비저닝에 맞게 다시 서명되며 최종 IPA의 `aps-environment=production`, Apple 로그인 권한, `get-task-allow=false`를 확인해야 한다.

운영 광고 IPA 생성:

```sh
flutter pub get
python3 scripts/configure_ads.py --platform ios
flutter build ipa --release \
  --export-options-plist=ios/ExportOptions-AppStore.plist \
  --dart-define-from-file=build/admob/ios/defines.json
```

테스트용 IPA는 마지막에 `--dart-define=NEWS_ADS_TEST=true`를 추가한다. 실제 광고를 직접 클릭하거나 송출 테스트하지 않는다.

Archive: `build/ios/archive/Runner.xcarchive`. IPA: `build/ios/ipa/`. Flutter가 export에 실패해도 종료 코드가 0일 수 있으므로 IPA 존재와 export 로그를 반드시 확인한다. Apple 인증이 필요한 경우 Xcode → Settings → Accounts에서 해당 팀 계정에 로그인한다. 배포 인증서 오류라면 Manage Certificates에서 Apple Distribution 인증서와 개인키를 준비한다. 기존 인증서를 임의로 폐기하지 않는다.

이전 Bundle ID `com.TicketDiary.TicketDiary`로도 IPA를 생성했지만, 현재는 사용자가 내려받은 새 `com.ticketdiary.app`용 Firebase plist를 원본 그대로 적용했다. 최신 빌드/서명 검증 상태는 아래 **공식 Firebase 설정 교체** 절을 따른다. 기존 Apple Distribution 인증서는 팀이 같아 재사용할 수 있으며, 앱별 프로비저닝은 새 ID와 일치해야 한다. 새 Bundle ID로 Archive 생성이 성공한 뒤 export만 다시 수행할 때 사용하는 명령은 다음과 같다.

```sh
xcodebuild -exportArchive \
  -archivePath build/ios/archive/Runner.xcarchive \
  -exportPath build/ios/ipa \
  -exportOptionsPlist ios/ExportOptions-AppStore.plist \
  -allowProvisioningUpdates
```

다른 개발 환경에서 자동 서명이 배포 인증서/프로비저닝을 준비하지 못하면 Xcode → Settings → Accounts의 계정 로그인 및 팀 선택 → Manage Certificates → Apple Distribution을 확인한다. 계정 인증은 사용자 본인이 진행하며 Apple 로그인용 `.p8` 키나 Firebase APNs `.p8` 키로 대체하지 않는다. 새 IPA를 생성한 뒤 배포 서명, APNs `production`, Apple 로그인 권한, `get-task-allow=false`를 다시 검증해야 한다. 서명/권한 구성 확인과 실제 푸시 수신·서버 Apple 로그인 성공 확인은 별도다.

### iOS 식별자 통일 후 콘솔 작업

1. **자동 준비 확인 완료**: Xcode가 Team `ST7PF93JTY`의 `com.ticketdiary.app`용 개발 프로비저닝을 생성했다. 프로필에서 Push Notifications(`development`)와 Sign in with Apple(`Default`)을 확인했다. Apple Developer → Identifiers에서 새 App ID의 설정을 확인할 수 있으며 중복 생성이나 기존 App ID/인증서 삭제는 필요 없다. 배포용 프로비저닝은 새 IPA export 때 별도 검증한다.
2. **등록·설정 교체 완료**: 사용자가 기존 Firebase 프로젝트 `ticketdiary-530a0`에 Bundle ID `com.ticketdiary.app`인 iOS 앱을 등록했다. 공식 plist를 원본 그대로 적용하고 최종 IPA에도 동일한 파일이 포함된 것을 검증했다.
3. Firebase 프로젝트 설정 → Cloud Messaging에서 새 iOS 앱의 APNs 키 설정을 확인한다. 기존 키가 새 Bundle ID를 허용하는 범위인지 확인하고 필요한 개발/운영 설정을 연결한다. APNs 키와 Apple 로그인 키는 용도가 다르다.
4. Kakao Developers에서 앱이 사용하는 기존 네이티브 앱 키의 iOS Bundle ID를 `com.ticketdiary.app`에 맞춘다. Android도 `com.ticketdiary.app`으로 등록하되 Android 키 해시는 별도로 등록한다. 앱 키 자체는 코드에서 변경하지 않는다.
5. Apple 로그인용 키의 Primary App ID/그룹이 새 App ID를 지원하는지 확인한다. 새 App ID로 기존 테스트 계정의 사용자 식별이 달라질 수 있으므로 로그인 결과만 보고 계정을 임의 병합하지 않는다. 필요한 경우 해당 App ID용 키를 준비해 서버 담당자와 안전하게 전달한다.
6. 서버 담당자: iOS 네이티브 Apple 로그인 `client_id` 및 허용 토큰 audience를 `com.ticketdiary.app`에 맞춘다. client secret을 서버에서 생성하는 설정과 코드 교환/탈퇴 시 토큰 폐기도 같은 client를 사용해야 한다. Team ID는 유지하며 Key ID/키 파일은 실제 연결한 키 기준으로 확인한다. Flutter는 네이티브 API를 사용해 코드·challenge를 서버로 전달하므로 Dart에 별도 client_id 상수를 추가하지 않는다. 웹용 Services ID를 사용 중이라면 네이티브 ID와 구분해 유지한다.
7. App Store Connect의 앱 기록을 새 Bundle ID에 연결한다. 아직 빌드를 업로드하지 않은 기록은 Bundle ID를 바꿀 수 있지만, 이미 업로드한 기록은 변경할 수 없어 새 앱 기록이 필요하다. 이 작업에서 스토어 업로드는 하지 않는다.
8. 위 IPA 명령으로 다시 빌드하고 서명 검증 후 테스트 광고를 쓰는 TestFlight 빌드에서 로그인·푸시·회원탈퇴·공유를 실제로 확인한다. 새 Bundle ID의 앱은 기존 설치와 별개이며 기존 로컬 데이터가 자동 이전되지 않는다.

공식 안내: [Apple Bundle ID 변경](https://developer.apple.com/documentation/xcode/changing-the-bundle-identifier), [Firebase iOS 앱 등록](https://firebase.google.com/docs/ios/setup/), [Apple 로그인 키](https://developer.apple.com/help/account/capabilities/create-a-sign-in-with-apple-private-key), [FCM APNs 설정](https://firebase.google.com/docs/cloud-messaging/ios/get-started).

## clean 후 복구

```sh
flutter clean
flutter pub get
python3 scripts/configure_ads.py --platform android
python3 scripts/configure_ads.py --platform ios
```

그다음 위 플랫폼별 명령을 실행한다. 광고 defines는 재생성되며 서명 키/설정은 유지된다. 이미 업로드한 버전이 있다면 다음 제출 전에 `--build-number`를 기존보다 높여야 한다.

## 검증 기록 — 2026-12-23

### 패키지명 변경 직후 기록 (공식 Firebase 설정 적용 전)

아래 패키지명 변경 당시의 Firebase 설정 누락 오류는 공식 설정 파일 교체 전 기록이다. 설정 파일 교체 및 최신 검증은 아래의 **공식 Firebase 설정 교체** 절을 따른다.

- applicationId/namespace와 Kotlin 4개 클래스의 package/경로를 `com.ticketdiary.app`으로 변경했다. Activity 및 FileProvider는 상대 클래스명을 사용하고 provider authority는 `${applicationId}.story_provider`이므로 새 패키지명을 따른다. Kotlin 구현은 package 선언 이외에 변경하지 않았음을 비교 검증했다.
- Android 패키지명 변경 당시 iOS 파일은 유지했으며, 이후 사용자의 추가 요청으로 iOS Runner/RunnerTests와 export 대상도 `com.ticketdiary.app`으로 통일했다. Android 업로드 키·서명 설정, 광고 ID 및 백엔드 코드는 유지한다.
- Debug APK / Release AAB 빌드 모두 실행했으나 `processDebugGoogleServices` / `processReleaseGoogleServices`에서 `No matching client found for package name 'com.ticketdiary.app'` 오류로 실패했다. 새 패키지용 산출물은 아직 없다. 기존 `build/`에 남은 APK/AAB는 이전 패키지용이므로 새 출시 파일로 사용하지 않는다.
- 현재 Firebase JSON은 `ticketdiary-530a0` 프로젝트의 이전 Android 앱용이다. 브라우저 도구가 `The browser access host is unavailable`을 반환하여 Firebase·카카오 콘솔 등록은 수행하지 못했다. 위 콘솔 작업 후 새 파일을 교체하고 빌드를 재검증해야 한다.
- `git diff --check` 통과. 로그: `/tmp/ticketdiary-package-android-debug.log`, `/tmp/ticketdiary-package-android-release.log`.
- iOS의 Runner/RunnerTests Debug·Profile·Release 식별자와 export 대상 변경, plist 형식 검사 통과. 기존 Firebase 복사 스크립트를 새 Bundle ID 환경으로 실행하면 이전 plist를 거부하는 것을 확인했다. 새 `GoogleService-Info.plist` 교체가 필요하다.
- Xcode 자동 서명으로 `iOS Team Provisioning Profile: com.ticketdiary.app` 생성 확인. application-identifier `ST7PF93JTY.com.ticketdiary.app`, APNs `development`, Apple 로그인 `Default`, `get-task-allow=true`, 만료 2027-12-22 17:56:32 UTC. 개발용 프로필 확인이며 배포 IPA 완성을 의미하지 않는다.
- 새 Bundle ID로 `flutter build ipa --release --no-pub --export-options-plist=ios/ExportOptions-AppStore.plist --dart-define-from-file=build/admob/ios/defines.json` 실행. Xcode 작업 후 `Firebase BUNDLE_ID does not match the Runner bundle identifier`로 Archive 실패(종료 코드 1). 새 IPA는 생성하지 못했다. 로그: `/tmp/ticketdiary-bundle-ios-release.log`. 기존 IPA/검증 JSON은 이전 Bundle ID 결과이므로 새 출시 파일로 사용하지 않는다.

### 공식 Firebase 설정 교체

사용자 요청에 따라 `/Users/ihyeonbin/Downloads/google-services.json` 및 `/Users/ihyeonbin/Downloads/GoogleService-Info.plist`를 그대로 복사했다. 설정 파일의 키/값·서식은 수정하지 않았다. Android JSON의 이전·신규 client 두 항목도 모두 보존했다. 원본과 대상 파일의 바이트 일치 및 SHA-256 일치를 검증했다.

이전 설정 두 개는 프로젝트 외부 `/Users/ihyeonbin/TicketDiary-config-backups/firebase-20261223-032046-5dgyg73l`에 먼저 백업했다. 해당 폴더의 `backup-manifest.json`에 원본/대상/백업 경로와 교체 전후 해시를 기록했다. 백업 폴더는 `0700`, 백업 및 프로젝트 설정 파일은 `0600` 권한이며 두 프로젝트 설정 파일은 Git 제외 대상이다.

- 프로젝트: `ticketdiary-530a0`, Android applicationId 및 iOS Runner Bundle ID: `com.ticketdiary.app`.
- 새 Android Firebase 앱 ID: `1:485144612423:android:74671ba0bbb97aaa44eb62`.
- 새 iOS Firebase 앱 ID: `1:485144612423:ios:95c0efc75495894b44eb62`.
- `firebase_options.dart`/`DefaultFirebaseOptions`는 사용하지 않는다. `Firebase.initializeApp()`이 네이티브 설정을 읽는 기존 방식을 유지한다.
- Android Google Services 플러그인 4.4.2 적용 확인. Debug/Release 생성 리소스가 JSON의 신규 client를 선택하고 앱 ID·프로젝트·Sender ID·API key가 공식 파일과 일치하는지 검사했다.
- iOS plist는 Runner Target의 `Copy Firebase Configuration` 빌드 단계로 앱에 포함한다. 일반 Copy Bundle Resources/Target Membership에 중복 추가하지 않았다. 복사 스크립트의 Bundle ID 검사와 바이트 보존 복사를 확인했다.
- FCM은 iOS APNs 토큰 확인 후 FCM 토큰을 받아 `/settings/fcm-token`에 등록하며, 토큰 갱신/계정 변경 시 재등록한다. 관련 코드를 유지했다. 실제 기기 토큰·서버 응답·푸시 수신은 별도 확인 사항이다.
- `flutter pub get` 성공. 의존성 버전 변경 없음.
- `flutter analyze --no-pub`: 기존 warning 3개(`_showDebugAddTestTicketFlow`, `_setBlogDraft`, `_drop`)와 info 1개(`summary_date_picker.dart`의 불필요한 import)로 종료 코드 1. Firebase 관련 분석 오류 없음. 관련 없는 코드는 수정하지 않았다.
- `flutter test --no-pub test/fcm_service_test.dart test/notifications_screen_test.dart`: 25개 통과(모의 SDK/API 테스트).
- Android Debug APK 빌드 성공. 최종 APK의 패키지명 및 신규 Firebase 앱 ID·프로젝트 포함, 이전 Firebase 앱 ID 미포함 확인.
- Android Release AAB 빌드 성공(67.7MB). 최종 AAB의 패키지명, 신규 Firebase 앱 ID 및 프로젝트, 운영 Android AdMob 앱/광고 단위 ID 확인. 이전 Firebase 앱 ID 미포함. `jarsigner -verify` 통과 및 기존 업로드 인증서 지문 일치 확인.
- iOS Release Archive 및 App Store IPA 생성 성공. 최종 IPA의 Bundle ID `com.ticketdiary.app`, Firebase plist 원본 바이트 일치, 새 Firebase 앱 ID 및 운영 iOS 광고 ID 확인. `codesign --verify --deep --strict` 통과, Apple Distribution 서명, 새 Bundle ID의 Store 프로비저닝, APNs `production`, Apple 로그인 `Default`, `get-task-allow=false` 확인.
- 산출물: `build/app/outputs/flutter-apk/app-debug.apk`, `build/app/outputs/bundle/release/app-release.aab`, `build/ios/ipa/ticketdiary.ipa`. 버전은 기존 `1.0.0 (1)`을 유지했다. 스토어에 이미 동일 빌드 번호를 업로드했다면 다음 업로드용 빌드 번호를 올려야 한다.
- 검증 요약: `build/firebase-config-verification.json`, `build/ios/ipa/signing-verification.json`. 새 산출물 기준으로 기록을 갱신했다. IPA 및 AAB는 운영 광고 설정이며 직접 광고를 실행하거나 클릭하지 않았다.
- AdMob 양쪽 설정 `--check` 통과. AdMob·초기화·FCM·로그인 코드 및 의존성 파일은 이번 설정 교체에서 유지했다.
- 백업과 다운로드 원본/프로젝트 파일의 해시를 빌드 후 다시 확인했다. `pubspec.yaml`, `pubspec.lock`, `Podfile.lock`, AdMob 설정/코드, Firebase 초기화/FCM/로그인 코드, Android Gradle 및 Xcode 프로젝트의 교체 전후 해시가 동일하다. 백엔드 수정·커밋·푸시·스토어 업로드는 하지 않았다.
- 실제 기기의 FCM 토큰 발급·서버 등록·푸시 수신은 이번 파일 교체/빌드/모의 테스트로 확인되지 않는다. 새 iOS 앱의 Firebase APNs 연결, 카카오 콘솔 플랫폼 정보, 서버 Apple 로그인 client_id 설정은 별도로 확인해야 한다.
- 로그: `/tmp/ticketdiary-firebase-pub-get.log`, `/tmp/ticketdiary-firebase-analyze.log`, `/tmp/ticketdiary-firebase-tests.log`, `/tmp/ticketdiary-firebase-android-debug.log`, `/tmp/ticketdiary-firebase-android-release.log`, `/tmp/ticketdiary-firebase-ios-release.log`.

### 패키지명 변경 전 서명 준비 기록

- Android 운영 Release AAB 생성 성공(67.7MB).
- `jarsigner -verify` 통과. AAB 서명자 `CN=TicketDiary Upload, OU=Mobile, O=TicketDiary, C=KR` 및 SHA-256이 위 공개 인증서와 일치. Android 업로드 인증서는 자체 서명이며 jarsigner의 인증서 신뢰 체인/타임스탬프 경고는 별도 기록했다.
- AAB의 기존 패키지명, Android AdMob 앱 ID 및 Android 운영 광고 단위 ID 유지 확인. iOS 광고 단위 ID 없음.
- `key.properties`를 잠시 분리한 상태에서 `validateReleaseKey`가 예상한 오류로 실패하고 `assembleDebug`가 성공하는 것을 검증한 뒤 원래 파일/권한 복원.
- 비공개 키와 설정의 Git 제외 및 `0600` 권한 확인. 공개 인증서에는 개인키 없음.
- 광고 설정 Python 테스트 7개 통과. iOS export plist와 Xcode 프로젝트 plist 형식 검증 통과.
- iOS Archive 생성 성공(250.5MB), `codesign --verify --deep --strict` 통과. Archive 자체는 개발용 서명이며 사용자 로그인 후 IPA export 시 정상적으로 배포용 서명으로 변경됐다.
- 최종 `build/ios/ipa/ticketdiary.ipa`를 임시 폴더에 풀어 `codesign --verify --deep --strict` 통과. Apple Distribution 서명자, Team/Bundle ID, App Store용 프로비저닝(기기 목록 및 enterprise 설정 없음), APNs `production`, Apple 로그인 `Default`, `get-task-allow=false` 확인. 프로비저닝 만료: 2027-12-22 17:31:41 UTC.
- 최종 IPA의 iOS 운영 AdMob 앱 ID 및 iOS 광고 단위 ID 유지 확인. Android 광고 단위 ID 없음. 기기에 설치/실행하지 않았으며 실제 광고 요청·클릭 없음. 검증 요약은 `build/ios/ipa/signing-verification.json`에도 저장했다.
- 사용 SDK: `/Users/ihyeonbin/.cache/ticketdiary/flutter-3.41.7/bin/flutter`. PATH의 Flutter가 다른 버전/경로를 가리키면 이 SDK 절대 경로로 위 명령을 실행한다.
- 로그: `/tmp/ticketdiary-signing-android-release.log`, `/tmp/ticketdiary-signing-debug.log`, `/tmp/ticketdiary-signing-ios-release.log`(최초 시도), `/tmp/ticketdiary-signing-ios-export.log`(로그인 후 성공).
- 키 백업, Play App Signing 등록, Firebase/카카오 콘솔 인증서 등록, 패키지명 변경, 스토어 업로드, 실제 광고 실행/클릭 및 실기기 테스트는 수행하지 않았다.

공식 문서: [Android 앱 서명](https://developer.android.com/studio/publish/app-signing), [Google의 com.example 업로드 제한 안내](https://developers.google.com/assistant/transactions/digital/dev-guide-digital-subscriptions#associate_an_android_app), [Flutter iOS 배포](https://docs.flutter.dev/deployment/ios).
