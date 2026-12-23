# AdMob 적용 및 검증 기록 — 2026-12-23

> 아래는 광고 설정 작업 당시의 검증 기록이다. 이후 Android·iOS 식별자를 `com.ticketdiary.app`으로 통일하고 사용자가 내려받은 공식 Firebase 설정 두 개를 그대로 적용했다. 새 식별자의 Debug APK, 서명된 Release AAB 및 App Store IPA 빌드·설정·서명 검증을 완료했다. 현재 상태는 [RELEASE_SIGNING.md](RELEASE_SIGNING.md)의 공식 Firebase 설정 교체 절을 따른다. 아래의 이전 식별자·debug 서명·unsigned 산출물 설명은 당시 기록이며 현재 상태를 의미하지 않는다.

## 적용 범위

최종 변경 범위는 `Prontend` 폴더다. 백엔드에 추가했던 공개 라우터·파일·테스트·문서를 제거하고 `backend/app/main.py`의 두 추가 줄을 되돌렸다. app-ads.txt는 프론트 폴더에 생성하며 웹서버 정적 파일로 별도 게시한다.

실제 ID는 `ads.production.local.json`에 저장하고 기존 `scripts/configure_ads.py`로 두 플랫폼에 적용했다. 네이티브 앱 ID, 플랫폼별 Dart 단위 ID, 운영 API, 모든 app-ads.txt 사본이 사용자 제공 값과 일치함을 검사했다. 로컬 JSON과 `build/`는 Git에서 제외된다.

- Debug·Profile: 운영 defines를 전달해도 Google 테스트 단위 ID만 선택.
- Release: 실제 단위 ID 사용. 값 누락·형식 오류·Google 테스트 게시자·앱/단위 게시자 불일치 시 초기화/요청 차단.
- 테스트 Release: `NEWS_ADS_TEST=true`를 명시할 때 Google 테스트 광고.
- 기존 비개인화 요청, UMP 동의 갱신 → 필요 시 동의창 → `canRequestAds()` 확인 → SDK 초기화 순서를 유지.
- 소식 광고 카드 UI·노출 위치·빈도·네이티브 팩토리와 로그인/OCR/알림 코드는 수정하지 않음.
- 광고 풀은 요청 페이지를 기록해 중복 요청/실패 후 반복 요청을 방지하며 화면 종료·개인정보 변경 시 캐시를 dispose한다. 종료 후 도착한 광고도 dispose하는 회귀 테스트 통과. 실제 기기 메모리 프로파일링은 수행하지 않음.
- UMP 실제 동의 화면, AdMob 계정 승인·유형·송출은 콘솔/실기기 미검증. 테스트 모드는 기존대로 UMP를 생략한다.
- 실제 광고 실행·클릭 테스트, 커밋·푸시·외부 배포·스토어 제출은 하지 않음.

## 검증 환경과 결과

프로젝트 `android/local.properties`가 가리키던 `/Users/ihyeonbin/.cache/ticketdiary/flutter-3.41.7/bin/flutter` 사용(Flutter 3.41.7 / Dart 3.11.5). 별도 Documents Flutter는 `--version`부터 응답하지 않아 해당 실행만 중단하고 프로젝트 SDK 사용. Xcode 26.4.1.

| 검사 | 결과 |
|---|---|
| configure_ads Android/iOS `--check` 및 적용 | 모두 성공 |
| Python 광고 설정 테스트 | 7개 통과 |
| flutter pub get | 성공, pubspec/lock 버전 변경 없음 |
| 변경한 Dart 파일 대상 analyze | 문제 없음 |
| 전체 flutter analyze | 경고 3개·info 1개로 종료 코드 1 |
| 전체 flutter test | 390개 통과·1개 건너뜀·16개 실패 |
| 운영 defines를 넣은 광고 전용 Flutter 회귀 테스트 | 12개 통과 |
| Android Debug APK | 성공, APK 실제 AdMob 앱 ID 확인 |
| Android Release AAB | 성공(67.7MB), 최종 AAB 실제 앱 ID·Android 단위 ID 확인. 기존 debug 인증서로 서명됨 |
| iOS 서명 없는 Release | 성공(53.1MB), 앱 plist의 실제 앱 ID·번들 ID 및 AOT의 iOS 광고 단위 ID 확인 |
| 외부 https://ticket-diary.com/app-ads.txt GET | HTTP 404, 서버 배포 필요 |

백엔드 경로 구현은 최종 변경에서 제외했다. 정적 파일의 실제 HTTP 응답은 웹서버 담당자가 게시 후 확인해야 한다. 앱 코드가 그대로이므로 위 Flutter 검사·빌드 결과는 기존 검증 기록을 유지했다.

전체 정적 분석 항목(광고 변경 대상 밖):

- `diary_screen.dart:2247`: 사용하지 않는 `_showDebugAddTestTicketFlow`
- `settings_screen.dart:280`: 사용하지 않는 `_setBlogDraft`
- `summary_calendar.dart:1394`: 사용하지 않는 `_drop`
- `summary_date_picker.dart:2`: 불필요한 physics import

전체 테스트 실패 항목(이번 작업에서 수정하지 않은 화면/테스트):

- `summary_screen_test.dart`: calendar and all three periods use a two-page report
- `summary_screen_test.dart`: latest request wins and failed refresh retains previous report
- `concert_envelope_render_test.dart`: 열린 봉투는 위쪽 덮개만 펼쳐진다
- `news_card_reason_test.dart`: 공연 찜 문구보다 프로필을 우선하고 이름을 툴팁으로 제공한다
- `concert_after_share_test.dart`: 공유 버튼 잠금 모드에서만 자물쇠 옆에 보인다
- `concert_section_scroll_test.dart`: 공연 후 뒷면: 아티스트 목록·셋리스트 칸이 따로 스크롤된다
- `summary_calendar_test.dart`: calendar selection survives switching through report periods
- `widget_test.dart`: shows diary home screen
- `concert_after_text_canvas_test.dart`: 후기 박스는 꾹 눌러 삭제하고 재진입해도 복구되지 않는다
- `concert_after_text_canvas_test.dart`: 편집모드에서만 후기 박스를 꾹 눌러 삭제할 수 있다
- `concert_after_page_contents_test.dart`: 사진을 누르면 원본이 화면에 크게 뜨고, 바깥을 누르면 닫힌다
- `concert_after_page_contents_test.dart`: 메모지를 꾹 누르면 편집 모드로 들어간다
- `concert_after_page_contents_test.dart`: 봉투를 열면 가로 3단 편지가 나타나고 바깥을 누르면 접힌다
- `concert_after_page_contents_test.dart`: 좁은 화면에서도 통합 편지는 세 문단을 유지한다
- `news_detail_overlay_poster_zoom_test.dart`: 포스터 자체를 눌러도 확대 화면이 닫히지 않는다
- `news_detail_overlay_poster_zoom_test.dart`: 포스터 바깥(여백)을 누르면 확대 화면이 닫힌다

통계 화면 테스트는 `TabNavCoordinator.init()` 누락, 나머지는 UI 요소/문구/좌표·픽셀 수·탭 동작 기대값 불일치 등이다. 실패 로그를 근거로 앱 전체가 정상이라고 판정하지 않았다. 광고 전용 4개 테스트 파일은 운영 defines를 전달한 별도 실행에서 모두 통과했다.

로컬 원본 로그: `/tmp/ticketdiary-admob-analyze.log`, `/tmp/ticketdiary-admob-tests.log`, `/tmp/ticketdiary-admob-targeted-tests.log`, `/tmp/ticketdiary-admob-android-debug.log`, `/tmp/ticketdiary-admob-android-release.log`, `/tmp/ticketdiary-admob-ios-release.log`.

## 배포 전 필요한 작업

1. 웹서버 담당자: [정적 파일 게시 안내](APP_ADS_PUBLISH.md)에 따라 `Prontend/app-ads.txt`를 웹루트 또는 Nginx 정적 경로로 게시. 백엔드 코드 수정 없이 운영 URL에서 200/plain text 확인.
2. AdMob 관리자: 두 앱의 네이티브 단위 유형, 스토어 연결, 개인정보 보호 메시지 게시, app-ads.txt 확인 및 앱 인증/준비 상태 심사 확인. 결제·계정 인증 경고가 있으면 해소.
3. 스토어: Play 개발자 웹사이트 및 App Store 마케팅 URL에 개발자 도메인 등록. SDK에 맞는 개인정보처리방침/앱 개인정보/데이터 보안/광고 포함 여부 업데이트.
4. Android: `com.example.ticketdiary`를 유지할지 결정하고 Firebase·카카오·AdMob·Play 설정 일치 확인. 기존 debug signingConfig를 업로드용 서명으로 교체하는 별도 작업 필요. 이번 작업에서는 패키지명/서명 변경 없음.
5. iOS: `com.TicketDiary.TicketDiary` 유지. 배포 인증서/프로비저닝을 갖춘 IPA Archive와 TestFlight 검증 필요.
6. 전체 테스트 실패 항목 정리, 테스트 광고 환경에서 기기별 카드·AdChoices·오류 복구 확인. 실제 광고를 클릭해 테스트하지 않음.

정확한 운영 빌드 명령 및 clean 복구는 [ADS_SETUP.md](ADS_SETUP.md)에 있다.

## 수정·생성 파일

| 구분 | 파일 |
|---|---|
| 운영 설정(로컬 전용) | `Prontend/ads.production.local.json` |
| 네이티브 앱 ID·SKAdNetwork | `Prontend/android/app/src/main/AndroidManifest.xml`, `Prontend/ios/Runner/Info.plist` |
| 광고 모드·ID 안전 검사 | `Prontend/lib/services/news_ad_service.dart` |
| 설정 도구·테스트 | `Prontend/scripts/configure_ads.py`, `Prontend/scripts/test_configure_ads.py`, `Prontend/test/news_ad_config_test.dart` |
| 공개 파일 | `Prontend/app-ads.txt` |
| 제외 규칙·문서 | `Prontend/.gitignore`, `Prontend/ADS_SETUP.md`, `Prontend/ADS_VALIDATION.md`, `Prontend/APP_ADS_PUBLISH.md` |
| 생성된 빌드 설정(Git 제외) | `Prontend/build/admob/android/defines.json`, `Prontend/build/admob/ios/defines.json`, 각 폴더의 `app-ads.txt` |

기존 미커밋 `ads.production.example.json`은 유지했으며 내용은 변경하지 않았다. 기존 설정 도구를 재사용하고 루트 app-ads.txt 생성만 추가했다. `.gitignore`에는 광고 로컬 JSON 제외와 이번 빌드로 생긴 Kotlin 세션 캐시 제외가 포함된다.


iOS 산출물 `build/ios/iphoneos/Runner.app`은 의도적으로 서명하지 않았다(`codesign`: code object is not signed at all). iOS 운영 단위 ID만 포함되고 Android 운영 단위 ID가 포함되지 않은 것을 확인했다. 설치/제출용 IPA는 별도 서명 빌드가 필요하다. SKAdNetwork 50개 항목도 최종 앱 plist에 포함된다.


Android 산출물은 `build/app/outputs/flutter-apk/app-debug.apk`와 `build/app/outputs/bundle/release/app-release.aab`이다. Release AAB의 인증서는 `CN=Android Debug`로 확인했으며 Play 제출용 서명은 아니다. 최종 AAB에는 Android 운영 단위 ID만 포함되고 iOS 운영 단위 ID는 포함되지 않는다. Debug/Release 병합 매니페스트의 minSdk 24 / targetSdk 36과 광고 앱 ID를 확인했다. Google Mobile Ads 9.3.0의 Android minSdk 24 요구사항을 충족하며, iOS 앱 target 15.0도 사용 중인 SDK 요구사항을 충족한다. 두 플랫폼 빌드에서 광고 관련 컴파일 오류는 없었다.

최종 `git diff --check`와 양쪽 설정 `--check`도 통과했다. 패키지명·번들 ID·서명 설정·pubspec/의존성 lock 파일은 변경하지 않았다.
