<div align="center">

<img src="assets/logo/app_icon.png" width="112" alt="TicketDiary 앱 아이콘">

# TicketDiary

### 티켓 한 장에, 그날의 모든 순간을.

공연을 기다리는 설렘부터 공연이 끝난 뒤의 여운까지.<br>
나의 공연 티켓과 기억을 한 권의 다이어리에 모으는 Android · iOS 앱입니다.

**1.0.0 출시 준비 중** · 실기기 최종 검증 및 스토어 제출 전

<p>
  <img src="https://img.shields.io/badge/Flutter-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/FastAPI-009688?style=flat-square&logo=fastapi&logoColor=white" alt="FastAPI">
  <img src="https://img.shields.io/badge/PostgreSQL-4169E1?style=flat-square&logo=postgresql&logoColor=white" alt="PostgreSQL">
  <img src="https://img.shields.io/badge/Android_%C2%B7_iOS-6B4F3A?style=flat-square" alt="Android 및 iOS">
</p>

[화면 미리보기](#화면-미리보기) · [주요 기능](#주요-기능) · [빠른 시작](#빠른-시작) · [개발 문서](#개발-문서)

</div>

---

## 공연의 시작부터, 오래 남을 기록까지

**TicketDiary**는 실물 티켓을 붙이고 메모를 남기던 경험을 모바일로 옮겼습니다. 종이 질감의 페이지와 티켓 카드, 페이지를 넘기는 움직임으로 나만의 공연 기록을 쌓아갑니다.

| 01 · 티켓을 모으고 | 02 · 공연을 기다리고 | 03 · 기억을 남겨요 |
| :--- | :--- | :--- |
| 카메라·갤러리에서 티켓을 등록하고 공연 정보를 확인합니다. | 다가오는 공연과 배송 상태, 제공된 셋리스트·타임테이블을 살펴봅니다. | 메모와 사진을 남기고 지도·통계로 관람 기록을 돌아봅니다. |

## 화면 미리보기

<table>
  <tr>
    <th width="20%">다이어리</th>
    <th width="20%">티켓 스캔</th>
    <th width="20%">공연 전</th>
    <th width="20%">소식</th>
    <th width="20%">결산</th>
  </tr>
  <tr>
    <td><img src="assets/screenshots/diary.jpg" width="200" alt="공연 티켓을 모아 보는 다이어리 화면"></td>
    <td><img src="assets/screenshots/scan.jpg" width="200" alt="카메라로 티켓을 등록하는 화면"></td>
    <td><img src="assets/screenshots/before.jpg" width="200" alt="공연 전 정보를 확인하는 화면"></td>
    <td><img src="assets/screenshots/news.jpg" width="200" alt="공연 소식을 카드로 탐색하는 화면"></td>
    <td><img src="assets/screenshots/summary.jpg" width="200" alt="관람 기록을 돌아보는 결산 화면"></td>
  </tr>
</table>

<sub>저장소에 보관된 개발 화면입니다. 최신 빌드의 문구·제공 기능은 일부 다를 수 있습니다.</sub>

## 주요 기능

| 기능 | 내용 |
| :--- | :--- |
| **티켓 등록 · OCR** | 카메라·갤러리 이미지에서 공연명, 날짜, 장소, 좌석 정보를 읽고 확인·수정해 등록합니다. 다일권 티켓도 관리합니다. |
| **티켓 다이어리** | 다가오는 공연과 지난 공연의 티켓을 모아 보고, 배송 상태와 수령 여부를 확인합니다. |
| **공연 전 · 후 기록** | 제공된 셋리스트·타임테이블과 곡 미리듣기를 확인하고, 공연 후 메모·사진·셋리스트를 기록합니다. |
| **공연 소식** | 공연 카드를 탐색하고 관심 공연을 찜합니다. 카드 사이에는 네이티브 광고가 배치됩니다. |
| **관람 결산** | 달력, 지도, 통계로 나의 공연 관람 기록을 돌아봅니다. |
| **공유 · 친구 연결** | 공연 기록을 카카오·인스타그램 등으로 공유하고, BLE 기반 주변 친구 연결을 이용합니다. |
| **알림** | 공연·티켓 관련 푸시 알림과 알림함을 제공합니다. |
| **계정** | 게스트 시작, 카카오 로그인, iOS Apple 로그인, 게스트 기록 이전 및 회원탈퇴를 지원합니다. |

### 현재 제공 범위

- **LLM 연동 배치는 비활성화되어 있습니다.** 자동 글 정리와 LLM에 의존하던 정보 중 제공할 수 없는 항목은 앱에서 **“추가 예정”**으로 표시합니다. 메모 직접 작성과 기존 기록 조회는 별도로 유지합니다.
- 셋리스트·타임테이블·아티스트 정보는 공연별 데이터 유무에 따라 표시됩니다.
- Apple 로그인과 iOS 푸시는 앱 코드에 반영되어 있습니다. 실제 동작에는 Apple·Firebase 콘솔 설정과 서버 연결이 필요합니다.
- Android·iOS의 공통 앱 식별자는 **`com.ticketdiary.app`**입니다. 출시 설정과 검증 기록은 [출시용 서명 안내](Prontend/RELEASE_SIGNING.md)에서 관리합니다.

## 시스템 구성

```mermaid
flowchart LR
    APP["TicketDiary · Flutter"] -->|HTTPS API| API["FastAPI"]
    APP --> ADS["Google AdMob · UMP"]
    API --> DB[(PostgreSQL)]
    API --> S3["AWS S3 · 이미지"]
    API --> OCR["Google Cloud Vision · OCR"]
    API --> DATA["공연 · 아티스트 · 음악 데이터"]
    API --> FCM["Firebase Cloud Messaging"]
    FCM -->|Android| APP
    FCM --> APNS["Apple Push Notification service"]
    APNS -->|iOS| APP
    API -. 연동 배치 비활성화 .-> LLM["LLM 서버 · 기존 코드 보관"]
```

| 영역 | 기술 |
| :--- | :--- |
| 모바일 | Flutter · Dart · Android / iOS 네이티브 연동 |
| API 서버 | Python · FastAPI · SQLAlchemy · Alembic · APScheduler |
| 데이터 · 파일 | PostgreSQL · AWS S3 · 기기 내 게스트 기록 저장 |
| 인증 | 게스트 · 카카오 · Sign in with Apple(iOS) · JWT |
| 알림 · 광고 | Firebase Cloud Messaging · APNs · Google Mobile Ads SDK · UMP |
| 공연 · 음악 | KOPIS · Setlist.fm · MusicBrainz · ListenBrainz · iTunes |
| 이미지 인식 | Google Cloud Vision OCR |
| 기존 LLM 구성 | vLLM · Qwen2.5-VL · RunPod — 현재 연동 배치 비활성화 |

## 저장소 구조

```text
TicketDiary/
├── Prontend/          # Flutter 앱, 플랫폼 설정, 앱 테스트
│   ├── lib/           # 화면 · 위젯 · 모델 · 서비스
│   ├── android/       # Android 네이티브 설정
│   ├── ios/           # iOS 네이티브 설정
│   ├── test/          # Dart 서비스·위젯 테스트
│   └── scripts/       # AdMob 설정 및 검증 도구
├── backend/           # FastAPI 서버, DB 마이그레이션, 배치
├── llm_server/        # 기존 LLM 연동 코드 및 문서
├── ble_rssi_probe/    # BLE 신호 측정용 개발 도구
├── assets/            # README용 로고와 화면 이미지
└── scripts/           # 공통 개발 보조 스크립트
```

프런트엔드 디렉터리 이름은 저장소의 실제 경로인 **`Prontend`**를 사용합니다.

## 빠른 시작

### 1. Flutter 앱 실행

Flutter SDK와 실행할 플랫폼의 개발 도구가 필요합니다. 현재 프로젝트의 Dart SDK 제약은 `^3.11.5`이며, iOS 빌드는 macOS와 Xcode를 사용합니다.

```bash
git clone https://github.com/minn232/TicketDiary.git
cd TicketDiary/Prontend

flutter doctor
flutter pub get

# 최초 설정: 기존 로컬 설정 파일은 보존합니다.
test -f env.local.json || cp env.example.json env.local.json
```

`env.local.json`의 `API_BASE_URL`을 사용할 서버 주소로 설정한 뒤 실행합니다. 아래 셸 예시는 macOS/Linux 기준입니다.

```bash
flutter devices
flutter run -d "기기_ID" --dart-define-from-file=env.local.json
```

| 실행 환경 | API 주소 예시 |
| :--- | :--- |
| iOS 시뮬레이터 → Mac의 로컬 서버 | `http://localhost:8000/api/v1` |
| Android Studio 에뮬레이터 → 개발 PC의 로컬 서버 | `http://10.0.2.2:8000/api/v1` |
| 실제 휴대폰 → 같은 네트워크의 개발 서버 | `http://<개발_PC의_LAN_IP>:8000/api/v1` |
| 운영 서버 연결 | `https://ticket-diary.com/api/v1` |

실제 휴대폰의 `localhost`는 휴대폰 자신입니다. LAN 연결에는 서버의 외부 인터페이스 바인딩과 방화벽 허용이 필요합니다. 운영 서버 연결 시 실제 계정·데이터에 요청이 전송됩니다.

### 2. 플랫폼별 연동 준비

아래 파일은 별도로 준비하는 로컬 설정입니다. Firebase 콘솔에서 **`com.ticketdiary.app`**에 맞는 공식 파일을 내려받고 내부 식별자를 임의로 바꾸지 않습니다.

| 항목 | 파일 또는 설정 위치 |
| :--- | :--- |
| Android Firebase | `Prontend/android/app/google-services.json` |
| iOS Firebase | `Prontend/ios/Runner/GoogleService-Info.plist` |
| API 환경 | `Prontend/env.local.json` |
| 운영 광고 | `Prontend/ads.production.local.json` |
| Android 출시 서명 | `Prontend/android/key.properties` 및 해당 업로드 키 |
| iOS 출시 서명 | Xcode Team · App ID · 프로비저닝 설정 |

iOS Firebase 파일은 **Copy Firebase Configuration** 빌드 단계가 앱에 포함합니다. Xcode의 리소스 복사 단계에 중복 추가하지 않습니다. 카카오·Apple 로그인과 푸시의 콘솔 설정은 [앱 개발 안내](Prontend/README.md)를 참고하세요.

### 3. 로컬 백엔드 실행

PostgreSQL과 외부 서비스 환경값을 먼저 준비합니다. 아래는 macOS/Linux 기준이며, 상세 환경변수와 Windows 실행 방법은 [백엔드 안내](backend/README.md)에 있습니다.

```bash
cd backend  # 저장소 루트 기준
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
test -f .env || cp .env.example .env

# .env에 개발용 DB와 필요한 외부 서비스 값을 입력한 후 실행합니다.
alembic upgrade head
uvicorn app.main:app --reload
```

`APP_DEBUG=true`이면 로컬 서버의 `/docs`에서 API 문서를 확인할 수 있습니다. LLM 서버는 현재 앱의 기본 실행 절차에 포함하지 않습니다.

## 검사와 출시 빌드

`Prontend`에서 실행합니다.

```bash
flutter analyze
flutter test
python3 scripts/test_configure_ads.py
```

백엔드 테스트는 [별도 테스트 안내](backend/README.md#35-테스트)를 먼저 확인하세요. 테스트 시작 시 로컬 DB의 테이블을 비우므로 개발 데이터와 분리된 테스트 DB가 필요합니다.

### 광고와 서명

Debug·Profile은 Google 테스트 광고를 사용합니다. Release는 운영 광고 설정을 빌드에 전달해야 하며, 테스트용 Release에는 `--dart-define=NEWS_ADS_TEST=true`를 추가합니다. 실제 광고를 직접 클릭해 테스트하지 않습니다.

운영 광고 설정 파일과 서명을 준비한 뒤 다음 명령으로 **로컬 배포 파일**을 생성합니다. 이 명령은 스토어에 업로드하지 않습니다.

```bash
# Android · AAB
python3 scripts/configure_ads.py --platform android
flutter build appbundle --release \
  --dart-define-from-file=build/admob/android/defines.json

# iOS · IPA (macOS / Xcode 필요)
python3 scripts/configure_ads.py --platform ios
flutter build ipa --release \
  --export-options-plist=ios/ExportOptions-AppStore.plist \
  --dart-define-from-file=build/admob/ios/defines.json
```

`flutter clean` 후에는 광고 설정 스크립트를 다시 실행해 `build/admob/`의 빌드 환경값을 복구합니다. `app-ads.txt`는 앱에 넣는 것과 별개로 도메인 루트에 게시해야 합니다. [게시 파일](Prontend/app-ads.txt)과 [서버 적용 안내](Prontend/APP_ADS_PUBLISH.md)를 참고하세요.

빌드 성공과 실제 서비스 동작 검증은 구분합니다. 출시 전에는 실기기에서 로그인·기록 이전·티켓 등록·알림 수신 및 탭 이동·회원탈퇴를 확인하고, 개인정보처리방침·계정 삭제 웹 경로·스토어 공개 정보를 준비합니다.

## 개발 문서

| 문서 | 내용 |
| :--- | :--- |
| [앱 개발 안내](Prontend/README.md) | Flutter 실행, 화면 구조, 로그인, 플랫폼별 푸시 설정 |
| [백엔드 안내](backend/README.md) | API, 환경변수, DB, 배치, 테스트 |
| [Apple 로그인 연동](Prontend/README.md#apple-로그인-ios) | iOS 로그인 흐름과 배포 준비 |
| [AdMob 설정](Prontend/ADS_SETUP.md) | 테스트·운영 광고 전환과 설정 도구 |
| [app-ads.txt 게시](Prontend/APP_ADS_PUBLISH.md) | 도메인 루트에 파일을 제공하는 방법 |
| [출시용 서명](Prontend/RELEASE_SIGNING.md) | Android·iOS 서명, 식별자, 빌드 검증 기록 |
| [LLM 서버 기록](llm_server/README.md) | 기존 추론 서버 구조와 연동 방식 |

## 기여자

| 기여자 | 담당 영역 |
| :--- | :--- |
| scj7565 | 백엔드 · DB · 서버 운영 · 앱 연동 |
| gamza | Flutter 앱 · CI 설정 |
| minn232 | 기존 LLM 서버 · 포스터 및 아티스트 정보 추출 |

---

<p align="center">
  <strong>TicketDiary</strong><br>
  <sub>공연이 끝나도, 기록은 계속됩니다.</sub>
</p>
