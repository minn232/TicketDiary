# 소식 탭 광고 설정

## 현재 적용 상태

- iOS와 Android에 Google AdMob 네이티브 광고를 연결했습니다.
- 카드 배경은 연한 노란색 `#FFF3C4`이며, `광고` 표시와 SDK의 AdChoices 버튼이 표시됩니다.
- 첫 페이지는 소식 4개만 표시합니다. 이후 2·4·6번째 페이지에는 광고 카드 1개와 소식 3개를 표시합니다. 밀린 소식은 다음 페이지로 이어집니다.
- 해당 페이지에 소식이 3개 이상 있을 때만 광고를 넣습니다. 따라서 전체 소식이 7개 미만이면 광고가 없습니다.
- 광고를 받기 전부터 연한 노란색의 빈 카드 자리를 확보합니다. 광고가 도착하면 보고 있는 페이지에서도 해당 카드 안에 바로 표시하며 소식 위치와 페이지 수는 바뀌지 않습니다. 로딩 중에는 카드 중앙에 시계방향으로 회전하는 원형 표시를 보여줍니다. 시각적인 로딩 문구는 없으며 스크린 리더에는 로딩 상태를 안내합니다. 광고 미수신 시에도 카드 자리를 유지하고 `광고를 불러오지 못했어요`로 바꿉니다. 상단 테이프 장식은 모든 상태에서 유지됩니다.
- 광고 페이지에서는 가로 간격을 줄여 이미지 공간을 확보합니다. 카드 영역이 124×234보다 작거나 시스템 글꼴 배율이 120%를 넘으면 광고를 생략합니다.
- 기본값은 **Google 테스트 광고**입니다. 릴리스 빌드에서도 아래 설정을 변경하기 전까지 테스트 광고이며 수익이 발생하지 않습니다.
- 광고가 사용자의 공연 상세/읽음 처리로 연결되지 않도록 분리했습니다. 클릭은 광고 SDK가 처리합니다.

## 실제 광고로 전환하기

1. AdMob에서 운영자 계정과 iOS·Android 앱을 등록하고 각 앱에 **네이티브 광고 단위**를 만듭니다. Firebase의 앱 ID와는 다릅니다.
2. 다음 두 파일의 Google 샘플 앱 ID를 본인 AdMob **앱 ID**(`ca-app-pub-…~…`)로 변경합니다.
   - iOS: `ios/Runner/Info.plist`의 `GADApplicationIdentifier`
   - Android: `android/app/src/main/AndroidManifest.xml`의 `com.google.android.gms.ads.APPLICATION_ID`
3. 플랫폼별 **광고 단위 ID**(`ca-app-pub-…/…`)를 빌드 시 전달합니다.

   ```sh
   flutter build ipa --release \
     --dart-define=NEWS_ADS_TEST=false \
     --dart-define=ADMOB_IOS_NEWS_UNIT_ID=ca-app-pub-YOUR_PUBLISHER/YOUR_IOS_UNIT

   flutter build appbundle --release \
     --dart-define=NEWS_ADS_TEST=false \
     --dart-define=ADMOB_ANDROID_NEWS_UNIT_ID=ca-app-pub-YOUR_PUBLISHER/YOUR_ANDROID_UNIT
   ```

   기존 API 주소 등 프로젝트의 다른 배포용 `--dart-define`도 함께 유지합니다. 실제 광고 모드인데 ID가 없거나 Google 테스트 ID이면 광고 요청을 중단합니다.
4. AdMob의 **개인정보 보호 및 메시지**에서 대상 지역에 필요한 동의 메시지를 설정합니다. 실제 광고 모드에서는 UMP 동의 상태를 확인하고 광고 요청이 허용될 때만 SDK를 초기화합니다. 개인정보 선택 재설정이 필요한 경우 앱 설정에 `광고 개인정보 설정` 버튼이 표시됩니다. 테스트 모드는 Google 샘플 ID를 사용하므로 UMP 메시지 확인을 생략합니다.
5. 개인정보처리방침과 App Store 개인정보 항목·Google Play 데이터 보안 항목에 실제 사용하는 광고 SDK의 수집/공유 내용을 반영합니다. 현재 구현은 비개인화 광고 요청이며 ATT 권한을 요청하지 않고, Android 광고 ID 권한도 제외했습니다. 비개인화 광고에도 개인정보 공개와 해당 지역 동의 요구사항은 적용될 수 있습니다. 추후 추적/개인화 광고를 활성화하면 관련 권한과 고지를 함께 검토해야 합니다.
6. 스토어 개발자 웹사이트 도메인 루트에 AdMob에서 제공한 `app-ads.txt`를 게시하고 앱 연결·소유권 확인·앱 준비 상태 심사를 완료합니다. iOS의 SKAdNetwork 목록은 Google 항목을 포함하며, 운영 광고 파트너에 필요한 추가 ID는 공식 문서에 맞춰 갱신합니다.
7. 개발 중에는 Google 테스트 ID를 유지하거나 AdMob 테스트 기기를 등록합니다. 운영 광고를 직접 클릭해서 테스트하지 않습니다. 실제 기기에서 광고 표시·AdChoices·클릭 후 복귀와 동의 설정 변경을 확인한 다음 배포합니다.

## 광고 끄기

빌드에 `--dart-define=NEWS_ADS_ENABLED=false`를 추가하면 광고를 요청하거나 표시하지 않습니다. 원격 설정이 아니므로 설치된 앱에는 새 빌드가 필요합니다.

## 관련 파일과 확인 방법

- 배치/페이지 이동: `lib/services/news_page_layout.dart`, `lib/screen/news_screen.dart`
- 로딩/실패/동의 처리: `lib/services/news_ad_service.dart`
- 배경: `lib/widgets/news_ad_card.dart`
- 네이티브 광고 구성: `ios/Runner/NewsNativeAdFactory.swift`, `android/app/src/main/kotlin/com/example/ticketdiary/NewsNativeAdFactory.kt`
- 회귀 테스트: `flutter test test/news_ads_test.dart test/news_screen_flow_test.dart test/news_card_identity_test.dart`
- iOS 사전 로딩 배치 테스트: `ios/RunnerTests/RunnerTests.swift`의 `testPreloadedAdAssetsStayInsideCardBeforeFlutterMounts`. 화면에 붙이기 전과 크기 변경 후에 광고 요소가 카드 안에 있는지, 영상 영역이 최소 120×120인지 확인합니다. 네이티브 카드는 유효한 초기 크기로 만들고, 실제 화면에 붙어 배치가 완료된 뒤 미디어와 광고를 SDK에 등록합니다. 없는 선택 요소는 등록하지 않습니다.

공식 안내: [Flutter 네이티브 광고](https://developers.google.com/admob/flutter/native/platforms), [개인정보 동의](https://developers.google.com/admob/flutter/privacy), [iOS 설정](https://developers.google.com/admob/ios/quick-start), [앱 준비 상태 및 소유권 확인](https://support.google.com/admob/answer/14538460).
