# 소식 탭 광고 설정

## 현재 적용 상태

- iOS와 Android에 Google AdMob 네이티브 광고를 연결했습니다.
- 카드 배경은 연한 노란색 `#FFF3C4`이며, `광고` 표시와 SDK의 AdChoices 버튼이 표시됩니다.
- 첫 페이지는 소식 4개만 표시합니다. 이후 2·4·6번째 페이지에는 광고 카드 1개와 소식 3개를 표시합니다. 밀린 소식은 다음 페이지로 이어집니다.
- 해당 페이지에 소식이 3개 이상 있을 때만 광고를 넣습니다. 따라서 전체 소식이 7개 미만이면 광고가 없습니다.
- 광고를 받기 전부터 연한 노란색의 빈 카드 자리를 확보합니다. 광고가 도착하면 보고 있는 페이지에서도 해당 카드 안에 바로 표시하며 소식 위치와 페이지 수는 바뀌지 않습니다. 로딩 중에는 카드 중앙에 시계방향으로 회전하는 원형 표시를 보여줍니다. 시각적인 로딩 문구는 없으며 스크린 리더에는 로딩 상태를 안내합니다. 광고 미수신 시에도 카드 자리를 유지하고 `광고를 불러오지 못했어요`로 바꿉니다. 상단 테이프 장식은 모든 상태에서 유지됩니다.
- 광고 페이지에서는 가로 간격을 줄여 이미지 공간을 확보합니다. 카드 영역이 124×234보다 작거나 시스템 글꼴 배율이 120%를 넘으면 광고를 생략합니다.
- **Debug·Profile은 항상 Google 테스트 광고**입니다. 운영 설정 파일을 전달해도 실제 광고 단위를 요청하지 않습니다. Release는 실제 광고 모드이며 플랫폼별 운영 ID가 빠지거나 잘못되면 광고 요청을 중단합니다. 테스트용 Release는 `--dart-define=NEWS_ADS_TEST=true`를 명시합니다.
- 광고가 사용자의 공연 상세/읽음 처리로 연결되지 않도록 분리했습니다. 클릭은 광고 SDK가 처리합니다.

## 실제 광고로 전환하기

1. AdMob에서 운영자 계정과 iOS·Android 앱을 등록하고 각 앱에 **네이티브 광고 단위**를 만듭니다. Firebase의 앱 ID와는 다릅니다.
2. `ads.production.example.json`을 `ads.production.local.json`으로 복사하고 출시할 플랫폼의 값을 입력합니다. 로컬 파일은 Git에서 제외됩니다.
   - `ADMOB_IOS_APP_ID` / `ADMOB_ANDROID_APP_ID`: AdMob **앱 ID**(`ca-app-pub-…~…`).
   - `ADMOB_IOS_NEWS_UNIT_ID` / `ADMOB_ANDROID_NEWS_UNIT_ID`: **네이티브 광고 단위 ID**(`ca-app-pub-…/…`). ID 형식만으로 광고 종류는 알 수 없으므로 AdMob에서 네이티브 유형인지 확인합니다.
   - `APP_ADS_TXT`: AdMob → 앱 → app-ads.txt → 설정 방법에서 복사한 코드 스니펫을 그대로 입력합니다. 여러 줄이면 JSON의 줄바꿈 이스케이프 문자로 구분합니다. Google의 테스트 게시자 번호나 임의의 번호를 넣지 않습니다.
   - `API_BASE_URL`: 운영 HTTPS 주소. 예제는 `https://ticket-diary.com/api/v1`입니다.
   - iOS만 준비할 때 Android 값은 빈 문자열로 두어도 됩니다.
3. `Prontend` 디렉터리에서 설정을 검증·적용한 다음 빌드합니다.

   ```sh
   python3 scripts/configure_ads.py --platform ios --check
   python3 scripts/configure_ads.py --platform ios
   flutter build ipa --release \
     --export-options-plist=ios/ExportOptions-AppStore.plist \
     --dart-define-from-file=build/admob/ios/defines.json

   python3 scripts/configure_ads.py --platform android --check
   python3 scripts/configure_ads.py --platform android
   flutter build appbundle --release \
     --dart-define-from-file=build/admob/android/defines.json
   ```

   스크립트는 선택한 플랫폼의 네이티브 앱 ID(`Info.plist` 또는 `AndroidManifest.xml`)를 변경하고 `build/admob/<플랫폼>/defines.json`, 같은 폴더의 `app-ads.txt`, 그리고 `Prontend/app-ads.txt`를 생성합니다. 게시자 번호가 서로 다르거나 테스트 ID·누락된 값이면 적용하지 않습니다. 다른 플랫폼의 네이티브 설정은 변경하지 않습니다. 계정 인증·파일 게시·앱 빌드는 자동으로 수행하지 않습니다. 생성된 설정 파일에는 운영 API 주소와 실제 광고 모드가 포함됩니다. `flutter clean` 후에는 스크립트를 다시 실행합니다. 별도 배포 옵션이 있다면 빌드 명령에 함께 유지합니다. 실제 광고 모드에서 ID 누락·형식 오류·Google 테스트 ID·앱과 단위의 게시자 불일치가 있으면 SDK 초기화와 광고 요청을 중단합니다. Xcode에서 직접 Archive하거나 설정 파일 없이 `flutter build`만 실행하는 것은 운영 광고 빌드 절차가 아닙니다.
4. AdMob의 **개인정보 보호 및 메시지**에서 대상 지역에 필요한 동의 메시지를 설정합니다. 실제 광고 모드에서는 UMP 동의 상태를 확인하고 광고 요청이 허용될 때만 SDK를 초기화합니다. 개인정보 선택 재설정이 필요한 경우 앱 설정에 `광고 개인정보 설정` 버튼이 표시됩니다. 테스트 모드는 Google 샘플 ID를 사용하므로 UMP 메시지 확인을 생략합니다.
5. 개인정보처리방침과 App Store 개인정보 항목·Google Play 데이터 보안 항목에 실제 사용하는 광고 SDK의 수집/공유 내용을 반영합니다. 현재 구현은 비개인화 광고 요청이며 ATT 권한을 요청하지 않고, `com.google.android.gms.permission.AD_ID` 권한도 제외했습니다. SDK가 병합하는 Android AdServices 권한은 별도이며, 비개인화가 데이터 수집 없음 또는 동의 불필요를 뜻하지 않습니다. 비개인화 광고에도 개인정보 공개와 해당 지역 동의 요구사항은 적용될 수 있습니다. 추후 추적/개인화 광고를 활성화하면 관련 권한과 고지를 함께 검토해야 합니다.
6. 생성된 `build/admob/<플랫폼>/app-ads.txt`를 스토어 개발자 웹사이트 도메인 루트에 게시합니다. `ticket-diary.com`을 사용하면 `https://ticket-diary.com/app-ads.txt`에서 로그인 없이 HTTP 200과 파일 원문을 반환해야 합니다. `/api/v1/app-ads.txt`나 앱 내부 assets에 넣는 것으로는 대체되지 않습니다. 이미 파일이 있다면 다른 광고 판매자 행을 지우지 않고 병합합니다. iOS는 App Store Connect의 **마케팅 URL**에 개발자 웹사이트를 등록하고, Android는 Play 스토어 등록정보의 개발자 웹사이트에 등록합니다. 스토어 연결·소유권 확인·앱 준비 상태 심사를 완료합니다. iOS의 SKAdNetwork 목록은 2026-12-23 확인한 Google 공식 설정 예제의 Google 및 제3자 구매자 50개 ID를 반영했습니다.
7. 개발 중에는 Debug 또는 명시적인 테스트 Release만 실행합니다. 클릭 후 복귀 검증은 Google 테스트 광고에서만 수행하고, 운영 광고를 직접 요청·클릭하는 테스트를 하지 않습니다. 운영 UMP 메시지의 실기기 확인은 AdMob에 등록한 테스트 기기와 테스트 광고 설정으로 진행합니다. 현재 테스트 모드는 기존 동작대로 UMP를 생략하므로 동의 화면 자체는 별도 검증이 필요합니다.

## 광고 끄기

빌드에 `--dart-define=NEWS_ADS_ENABLED=false`를 추가하면 광고를 요청하거나 표시하지 않습니다. 원격 설정이 아니므로 설치된 앱에는 새 빌드가 필요합니다.

## 현재 남은 계정·서버 작업

- 두 플랫폼의 발급 ID와 app-ads.txt를 로컬 운영 설정에 반영했습니다. 실제 송출·계정 승인·외부 파일 게시는 아직 검증되지 않았습니다.
- 프론트/AdMob 관리자: 플랫폼별 앱·광고 단위 등록, 개인정보 보호 메시지 설정, 스토어 연결과 AdMob 상태 확인.
- 웹사이트 관리자: 생성된 app-ads.txt를 루트 경로에 게시하고 로그인·봇 차단 없이 원문이 열리는지 확인.
- 앱스토어 심사와 AdMob 준비 상태 검토는 별개입니다. 인증 완료가 매 요청의 광고 노출을 보장하지는 않습니다.

## 관련 파일과 확인 방법

- 배치/페이지 이동: `lib/services/news_page_layout.dart`, `lib/screen/news_screen.dart`
- 로딩/실패/동의 처리: `lib/services/news_ad_service.dart`
- 배경: `lib/widgets/news_ad_card.dart`
- 네이티브 광고 구성: `ios/Runner/NewsNativeAdFactory.swift`, `android/app/src/main/kotlin/com/ticketdiary/app/NewsNativeAdFactory.kt`
- 회귀 테스트: `flutter test test/news_ads_test.dart test/news_screen_flow_test.dart test/news_card_identity_test.dart`
- iOS 사전 로딩 배치 테스트: `ios/RunnerTests/RunnerTests.swift`의 `testPreloadedAdAssetsStayInsideCardBeforeFlutterMounts`. 화면에 붙이기 전과 크기 변경 후에 광고 요소가 카드 안에 있는지, 영상 영역이 최소 120×120인지 확인합니다. 네이티브 카드는 유효한 초기 크기로 만들고, 실제 화면에 붙어 배치가 완료된 뒤 미디어와 광고를 SDK에 등록합니다. 없는 선택 요소는 등록하지 않습니다.

공식 안내: [Flutter 네이티브 광고](https://developers.google.com/admob/flutter/native/platforms), [개인정보 동의](https://developers.google.com/admob/flutter/privacy), [iOS 설정](https://developers.google.com/admob/ios/quick-start), [앱 준비 상태 및 소유권 확인](https://support.google.com/admob/answer/14538460).

## 적용한 운영 설정

| 플랫폼 | AdMob 앱 ID | 네이티브 광고 단위 ID |
|---|---|---|
| Android | `ca-app-pub-2709534538423826~1898160042` | `ca-app-pub-2709534538423826/9865289132` |
| iOS | `ca-app-pub-2709534538423826~9134486388` | `ca-app-pub-2709534538423826/2054072713` |

운영 API: `https://ticket-diary.com/api/v1`. 광고 단위 이름: 소식카드광고(네이티브 고급형).

로컬 설정 `ads.production.local.json`은 Git 제외 대상이다. 새 개발 환경/CI에서는 이 파일을 별도로 준비한 뒤 위 설정 명령을 실행한다. 네이티브 앱 ID만으로는 Dart 광고 단위 ID가 전달되지 않는다.

## clean 후 복구 및 테스트 빌드

```sh
flutter clean
flutter pub get
python3 scripts/configure_ads.py --platform android
python3 scripts/configure_ads.py --platform ios
```

이후 위의 플랫폼별 운영 빌드 명령을 실행한다. `clean`은 로컬 설정 파일과 루트 `app-ads.txt`를 삭제하지 않는다. 플랫폼별 생성 파일은 다시 만들어야 한다.

```sh
# 운영 옵션이 있어도 Debug는 테스트 광고만 사용한다.
flutter build apk --debug --dart-define-from-file=build/admob/android/defines.json
# 서명 없는 iOS 운영 구성 컴파일 검증. 설치/제출 가능한 IPA는 아님.
flutter build ios --release --no-codesign --dart-define-from-file=build/admob/ios/defines.json
# 테스트용 Release가 필요할 때만 사용(스토어 제출용 명령이 아님).
flutter build apk --release --dart-define-from-file=build/admob/android/defines.json --dart-define=NEWS_ADS_TEST=true
```

## 서버 담당자에게 전달

`Prontend/app-ads.txt` 하나와 [정적 파일 게시 안내](APP_ADS_PUBLISH.md)를 웹서버 담당자에게 전달한다. 기존 웹루트 또는 Nginx의 정적 파일 경로로 제공하며 백엔드 애플리케이션 수정·배포는 필요하지 않다. 최종 변경 범위는 `Prontend` 폴더이며 외부 배포는 수행하지 않았다.

## 출시 식별자·서명 주의

- Android applicationId/namespace: `com.ticketdiary.app`으로 변경. 기존 Firebase 프로젝트에 새 Android 앱 등록 후 해당 google-services.json 교체 및 카카오 플랫폼의 패키지명 등록 필요. 완료 상태는 [RELEASE_SIGNING.md](RELEASE_SIGNING.md) 참조. AdMob 발급 ID는 유지하고 스토어 연결은 새 패키지명 기준으로 진행.
- Android Release: 별도 업로드 키를 사용하는 release signingConfig 적용. 키와 비밀번호는 Git에서 제외하며 누락 시 Release 빌드를 중단한다. 키 백업·공개 인증서 지문·정확한 빌드 절차는 [RELEASE_SIGNING.md](RELEASE_SIGNING.md) 참조.
- iOS Bundle Identifier: `com.ticketdiary.app`으로 통일. 새 Firebase iOS 앱 설정, Apple App ID·권한·프로비저닝, 서버 Apple 로그인 client_id 및 카카오 플랫폼 설정을 맞춘 후 새 IPA를 생성해야 한다. 이전 Bundle ID용 IPA는 새 앱의 출시 파일로 사용하지 않는다.
- Google Mobile Ads Flutter 9.3.0 / Android SDK 25.5.0·UMP 4.0.0 / iOS SDK 13.13.0·UMP 3.1.0 유지. 의존성 업그레이드는 수행하지 않음.
