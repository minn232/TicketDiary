<h1 align="left">
  <img src="assets/logo/app_icon.png" alt="" width="48" align="absmiddle">
  TicketDiary
</h1>

공연 티켓을 스캔해 다이어리처럼 모아 두고, 공연 전에는 예상 셋리스트와 타임테이블을, 공연 후에는 셋리스트·감상 메모·결산을 남기는 앱입니다. Flutter 앱, FastAPI 백엔드, 별도 GPU 서버의 LLM 세 부분으로 이뤄집니다.

<p align="center">
  <img src="assets/screenshots/diary.jpg" width="18%" alt="다이어리">
  <img src="assets/screenshots/scan.jpg" width="18%" alt="티켓 스캔">
  <img src="assets/screenshots/before.jpg" width="18%" alt="공연 전">
  <img src="assets/screenshots/news.jpg" width="18%" alt="소식">
  <img src="assets/screenshots/summary.jpg" width="18%" alt="결산">
</p>

| 디렉터리 | 내용 | 상세 문서 |
|----------|------|-----------|
| `Prontend/` | Flutter 앱(Android·iOS) | [Prontend/README.md](Prontend/README.md) |
| `backend/` | FastAPI + PostgreSQL API 서버, 정기 배치, 관리자 페이지 | [backend/README.md](backend/README.md) |
| `llm_server/` | 포스터·크롤 분석, 아티스트 추출, 블로그 초안 생성 서버(vLLM) | [llm_server/README.md](llm_server/README.md) |
| `scripts/`, `ble_rssi_probe/` | 개발용 보조 스크립트, BLE 신호 측정 도구 | |

- 운영 API: `https://ticket-diary.com/api/v1`
- 개인정보 처리방침: `https://ticket-diary.com/privacy`

---

## 주요 기능

- **티켓 스캔**: 카메라로 티켓을 찍으면 공연명·날짜·장소·좌석을 읽어 다이어리에 붙입니다(Google Vision OCR). 2일권·3일권은 같은 공연으로 묶습니다.
- **다이어리**: 티켓을 종이 다이어리 형태로 모아 보고, 페이지를 넘기며 지난 공연과 다가오는 공연을 확인합니다.
- **공연 전**: 예상 셋리스트, 페스티벌 타임테이블, 예매처 바로가기, 곡 미리듣기.
- **공연 후**: 실제 셋리스트, 감상 메모와 사진, 공연 결산(지도·통계), 카카오·인스타그램 공유.
- **소식**: 관심 아티스트와 비슷한 아티스트의 공연 소식, 찜하기.
- **주변 친구 연결**: 폰을 맞대거나 흔들어 일회용 카드로 친구와 연결합니다(BLE).
- **알림**: 공연·티켓 푸시 알림과 알림함.
- **계정**: 게스트로 시작해 카카오 로그인 또는 Apple 로그인(iOS)으로 데이터를 옮길 수 있고, 회원 탈퇴를 지원합니다.

---

## 기술 스택

| 영역 | 사용 기술 |
|------|-----------|
| 앱 | Flutter(Dart), Android·iOS |
| 백엔드 | Python, FastAPI, SQLAlchemy(async), Alembic, APScheduler |
| DB·저장소 | PostgreSQL, AWS S3 |
| 인증·알림 | JWT, 카카오 로그인, Apple 로그인(iOS), Firebase Cloud Messaging(Android·iOS APNs) |
| 외부 데이터 | KOPIS, Setlist.fm, MusicBrainz, ListenBrainz, iTunes, Google Cloud Vision |
| LLM | vLLM, Qwen2.5-VL-7B (RunPod GPU) |
| 배포 | AWS EC2, Cloudflare |

## 팀

| 담당 | 역할 |
|------|------|
| scj7565 | 백엔드, DB, 서버 운영, 앱 연동 |
| gamza | Flutter 앱, CI 설정 |
| minn232 | LLM 서버(포스터·아티스트 추출) |

---

## 구조

```
Flutter 앱 ──HTTPS──▶ FastAPI 백엔드 ──▶ PostgreSQL
                          │  ├─ KOPIS, Setlist.fm, MusicBrainz, ListenBrainz, iTunes (공연·셋리스트·아티스트 데이터)
                          │  ├─ Google Cloud Vision (티켓 OCR)
                          │  ├─ AWS S3 (이미지), Firebase FCM (푸시)
                          │  └─ 정기 배치(APScheduler)
                          └──▶ LLM 서버(RunPod GPU, Qwen2.5-VL) ──웹훅──▶ 백엔드
```

- 앱은 로그인 없이 쓰는 게스트 모드와 카카오·Apple(iOS) 로그인을 지원합니다. 게스트 데이터는 기기에 저장되고, 로그인하면 서버로 옮겨집니다.
- LLM 연동은 현재 **꺼져 있습니다**(GPU 비용). 백엔드 코드와 웹훅은 남아 있고, 크롤·아티스트 추출·블로그 초안 배치만 `backend/app/batch/scheduler.py`에서 주석 처리되어 있습니다. 그동안 아티스트 정보는 관리자 페이지에서 직접 채웁니다. 다시 켜는 절차는 [llm_server/README.md](llm_server/README.md)와 [backend/README.md](backend/README.md)를 보세요.

---

## 빠른 시작

### 백엔드

```bash
cd backend
python -m venv .venv
.venv\Scripts\activate           # Windows
source .venv/bin/activate        # macOS/Linux
pip install -r requirements.txt
cp .env.example .env             # 값 채우기(변수 설명은 backend/README.md 3.2)
alembic upgrade head
uvicorn app.main:app --reload
```

`APP_DEBUG=true`이면 http://localhost:8000/docs 에서 API 문서를 볼 수 있습니다. 테스트는 `pytest`이며, 시작할 때 **로컬 DB의 모든 테이블을 비웁니다**. `DATABASE_URL` 호스트가 `localhost`가 아니면 실행을 중단합니다.

### 앱

```bash
cd Prontend
cp env.example.json env.local.json     # API_BASE_URL 수정(최초 1회, 기존 파일은 덮어쓰지 않음)
flutter pub get
flutter run -d <기기_ID> --dart-define-from-file=env.local.json
```

- `API_BASE_URL`을 넘기지 않으면 `http://localhost:8000/api/v1`입니다. 실제 휴대폰에서는 접근 가능한 서버 주소를 써야 합니다(운영 서버는 `https://ticket-diary.com/api/v1`).
- iOS 시뮬레이터 예: `(cd Prontend && open -a Simulator && flutter run -d "iPhone 17" --dart-define-from-file=env.local.json)`
- 검사: `flutter analyze --no-pub`, `flutter test --no-pub`

### LLM 서버

GPU 서버에서 vLLM(8000번)과 FastAPI 래퍼(8002번)를 띄웁니다. 자세한 절차는 [llm_server/README.md](llm_server/README.md)입니다.
