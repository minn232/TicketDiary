# TicketDiary Backend

공연 티켓 다이어리 앱 **TicketDiary**의 백엔드 API 서버. FastAPI + PostgreSQL 기반이며, 티켓 OCR·공연 데이터 동기화·셋리스트·알림·소셜 기능을 제공한다.

- 운영 API: `https://ticket-diary.com/api/v1`
- 로컬 API: `http://localhost:8000/api/v1`
- Swagger UI: `http://localhost:8000/docs` (`APP_DEBUG=true`일 때만 노출, `/redoc`·`/openapi.json`도 동일)
- 헬스 체크: `GET /health`

---

## 1. 기술 스택

| 영역 | 사용 기술 |
|------|-----------|
| 웹 프레임워크 | FastAPI, Uvicorn |
| DB | PostgreSQL (SQLAlchemy 2.x async + asyncpg), Alembic 마이그레이션 |
| 인증 | JWT 액세스 토큰 + 리프레시 토큰(회전), 카카오 OAuth, Sign in with Apple(iOS), 게스트 로그인 |
| 배치 | APScheduler (서버 시간대 UTC 기준 cron) |
| 외부 데이터 | KOPIS(공연), Setlist.fm(셋리스트), MusicBrainz(아티스트 정규화·장르), ListenBrainz(유사 아티스트), iTunes(미리듣기), Spotify·YouTube(곡 링크) |
| OCR | Google Cloud Vision + 로컬 정규식 파싱 |
| 저장소·알림 | AWS S3(이미지), Firebase FCM(푸시) |
| 크롤링 | Playwright (예매처 페이지 스크린샷) |
| LLM 연동 | 별도 LLM 서버(RunPod GPU pod)에 크롤 분석·아티스트 추출·일기·감상 메모 요청, 결과는 웹훅으로 수신 |

> LLM 연동 배치(pod 시작/정지, 크롤·아티스트 추출·일기·감상 메모 전송)는 GPU 비용 때문에 현재 `scheduler.py`에서 주석 처리된 상태다. 코드와 웹훅 엔드포인트는 그대로 남아 있고, 다시 켤 때는 관련 job을 한꺼번에 해제해야 한다(시도만 켜면 pod이 정지되지 않는다).

---

## 2. 디렉터리 구조

```
backend/
├── app/
│   ├── main.py              # FastAPI 앱, 라우터·CORS·스케줄러 수명주기
│   ├── api/v1/
│   │   ├── router.py        # 라우터 등록(prefix 정의)
│   │   └── endpoints/       # auth, tickets, concerts, setlists, admin ...
│   ├── core/                # config(환경변수), database, deps(인증), security
│   ├── models/              # SQLAlchemy 모델
│   ├── schemas/             # Pydantic 요청/응답 스키마
│   ├── services/            # 비즈니스 로직·외부 API 클라이언트
│   └── batch/scheduler.py   # 정기 배치 등록
├── alembic/                 # DB 마이그레이션
├── static/                  # 관리자 페이지 HTML (admin*.html)
├── scripts/                 # 운영·백필·백테스트 스크립트
├── tests/                   # pytest
├── requirements.txt
└── .env.example
```

---

## 3. 시작하기

### 3.1 설치

```bash
cd backend
python -m venv .venv
.venv\Scripts\activate          # Windows
source .venv/bin/activate       # macOS/Linux

pip install -r requirements.txt
playwright install chromium     # 크롤링 기능을 쓸 때만
```

### 3.2 환경변수

`.env.example`을 복사해 `.env`를 만들고 값을 채운다.

```bash
cp .env.example .env
```

| 분류 | 변수 | 설명 |
|------|------|------|
| DB | `DATABASE_URL` | 비동기 URL (`postgresql+asyncpg://...`) |
| | `SYNC_DATABASE_URL` | 동기 URL (Alembic용) |
| 인증 | `SECRET_KEY`, `ALGORITHM` | JWT 서명 |
| | `ACCESS_TOKEN_EXPIRE_MINUTES` | 기본 1440(24시간) |
| | `REFRESH_TOKEN_EXPIRE_DAYS` | 기본 30 |
| 카카오 | `KAKAO_REST_API_KEY`, `KAKAO_REDIRECT_URI`, `KAKAO_CLIENT_SECRET`, `KAKAO_ADMIN_KEY` | Client Secret을 켠 경우 필수 |
| Apple | `APPLE_CLIENT_ID`, `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_PATH`, `APPLE_TOKEN_ENCRYPTION_KEY` | Apple 로그인용. 5.1 아래 설명 참고 |
| 공연 데이터 | `KOPIS_API_KEY`, `KOPIS_BASE_URL` | |
| | `SETLISTFM_API_KEY`, `SETLISTFM_BASE_URL` | |
| | `MUSICBRAINZ_BASE_URL`, `MUSICBRAINZ_USER_AGENT` | User-Agent에 연락처 필수 |
| | `LASTFM_*` | 현재 유사 아티스트는 ListenBrainz(인증 불필요)를 쓰며, Last.fm 값은 참고용 |
| OCR | `GOOGLE_VISION_API_KEY` | |
| 곡 링크 | `SPOTIFY_CLIENT_ID`, `SPOTIFY_CLIENT_SECRET`, `YOUTUBE_API_KEY` | 없으면 검색 화면 폴백만 동작 |
| 저장소 | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION`, `S3_BUCKET_NAME` | |
| 푸시 | `FIREBASE_CREDENTIALS_PATH` | |
| 관리자 | `ADMIN_API_KEY` | 관리자 API·페이지의 `X-Admin-Key` 헤더 |
| LLM | `LLM_EXTRACT_API_KEY`, `LLM_CRAWL_URL`, `LLM_ARTIST_URL`, `LLM_DIARY_URL`, `LLM_BLOG_URL` | LLM 서버 호출·웹훅 인증 |
| | `RUNPOD_*` | GPU pod 자동 시작/정지(비워두면 트리거 안 함) |
| 앱 | `APP_ENV`, `APP_DEBUG`, `CORS_ORIGINS` | |

### 3.3 DB 마이그레이션

```bash
alembic upgrade head
```

### 3.4 서버 실행

```bash
uvicorn app.main:app --reload
```

### 3.5 테스트

```bash
pytest                       # 전체
pytest tests/test_tickets.py # 파일 단위
```

테스트는 시작할 때 **로컬 DB의 모든 테이블을 TRUNCATE**한다. 안전장치로 `DATABASE_URL`의 호스트가 `localhost`/`127.0.0.1`이 아니면 실행을 중단한다. 외부 API는 목(mock)으로 대체한다.

---

## 4. API 공통 규칙

### 인증

로그인 후 받은 `access_token`을 요청 헤더에 담는다.

```
Authorization: Bearer <access_token>
```

- 액세스 토큰은 24시간 유효, 만료되면 `POST /auth/refresh`로 재발급한다.
- 리프레시 토큰은 회전 방식이라 재발급 때마다 새 토큰이 발급되고 이전 토큰은 폐기된다.
- 관리자 API는 `X-Admin-Key: <ADMIN_API_KEY>` 헤더를 쓴다.
- 인증이 없는 엔드포인트: `/auth/guest`, `/auth/kakao*`, `/auth/apple`, `/auth/apple/challenge`, `/auth/refresh`, `/app-config/*`, `/health`

### 에러 응답

```json
{ "detail": "에러 메시지" }
```

| 상태코드 | 의미 |
|----------|------|
| 401 | 인증 토큰 없음 또는 만료 |
| 403 | 권한 없음 |
| 404 | 리소스 없음 |
| 409 | 중복 |
| 413 | 파일 크기 초과 (이미지 최대 10MB) |
| 415 | 지원하지 않는 이미지 형식 |
| 422 | 요청 형식 오류 |

---

## 5. API 목록

모든 경로는 `/api/v1` 아래에 있다. 별도 표기가 없으면 인증이 필요하다.

### 5.1 인증 `/auth`

| 메서드 | 경로 | 설명 |
|--------|------|------|
| POST | `/auth/guest` | 디바이스 ID로 게스트 계정 생성/로그인 |
| GET | `/auth/kakao/url` | 카카오 OAuth URL 조회 |
| POST | `/auth/kakao` | 카카오 인증 코드로 로그인(신규면 가입) |
| POST | `/auth/migrate` | 게스트 데이터를 카카오 계정으로 이전 (게스트 토큰으로 호출) |
| GET | `/auth/apple/challenge` | Apple 인증용 nonce·challenge 발급(10분 유효) |
| POST | `/auth/apple` | Apple 인증 코드로 로그인(신규면 가입) |
| POST | `/auth/apple/migrate` | 게스트 데이터를 Apple 계정으로 이전 (게스트 토큰으로 호출) |
| POST | `/auth/refresh` | 액세스 토큰 재발급(리프레시 토큰 회전) |
| POST | `/auth/logout` | 리프레시 토큰 폐기 (204) |
| GET | `/auth/me` | 내 정보 |
| PATCH | `/auth/me` | 닉네임·프로필 이미지 수정 |
| DELETE | `/auth/me` | 회원 탈퇴, 데이터 삭제 (204) |

```json
// POST /auth/guest
{ "device_id": "unique-device-id-string" }

// 응답 (guest / kakao / apple / migrate 공통)
{
  "access_token": "eyJ...",
  "refresh_token": "...",
  "token_type": "bearer",
  "user_id": "uuid",
  "role": "guest"
}
```

`role`은 `guest`, `kakao_user`, `apple_user` 중 하나다. 스키마의 정확한 필드는 `app/schemas/auth.py` 참고.

**Apple 로그인**

- 앱이 `/auth/apple/challenge`로 받은 nonce로 Apple 인증을 하고, 서버가 일회용 authorization code를 Apple과 교환한 뒤 ID token의 서명·issuer·audience·만료·nonce를 검증한다.
- 이메일은 요청·저장하지 않는다. 계정은 검증된 `sub`로 구분하며 카카오 계정과 자동 병합하지 않는다. 이름은 표시용이고 기존 닉네임을 덮어쓰지 않는다.
- 게스트 이전은 사용자 ID를 유지한다. 이미 가입된 Apple 계정과 겹치면 409를 반환하고 게스트 기록은 그대로 둔다.
- 마지막 검증 후 24시간이 지나면 Apple refresh token을 재검증하고, 연결이 해제됐으면(`invalid_grant`) 세션과 FCM 토큰을 폐기한다.
- 회원 탈퇴는 Apple 토큰 폐기(`/auth/revoke`)가 성공한 뒤 데이터를 삭제한다. Apple 일시 장애면 계정을 보존하고 오류를 돌려줘 재시도하게 한다.
- 배포 순서: DB 백업 → `alembic upgrade head`(users에 Apple 컬럼 추가, `userrole`에 `apple_user` 추가) → 서버 `.env`에 `APPLE_*` 설정 → 재시작 → `GET /auth/apple/challenge`가 200인지 확인(503이면 키 경로·권한·환경변수 확인).
- `APPLE_PRIVATE_KEY_PATH`는 Sign in with Apple 키(.p8)이며 푸시용 APNs 키와 다른 키다. `.p8`은 서버 비밀 파일로 두고 Git에 넣지 않는다.
- `APPLE_TOKEN_ENCRYPTION_KEY`(Fernet)는 한 번만 생성해 따로 백업한다. 잃으면 기존 계정의 Apple 연결을 해제할 수 없다.

### 5.2 공연 `/concerts`

| 메서드 | 경로 | 설명 |
|--------|------|------|
| POST | `/concerts/scan` | 티켓 사진 OCR + KOPIS 공연 후보 검색 (multipart `image`, JPEG/PNG/HEIC/WebP) |
| GET | `/concerts/search?keyword=` | 공연 검색 |
| GET | `/concerts/{kopis_id}` | 공연 상세 |
| GET | `/concerts/{concert_id}/timetable` | 타임테이블 조회(없으면 404) |
| PUT | `/concerts/{concert_id}/timetable` | 타임테이블 등록/수정(upsert) |

- `/scan` 응답은 `extracted`(OCR로 뽑은 제목·아티스트·날짜·시간·장소·좌석·예매처·가격·배송일·`event_type`)와 `candidates`(KOPIS 후보 목록)로 구성된다. 없는 필드는 `null`이고, `event_type`은 `SOLO | FESTIVAL | UNKNOWN`이다.
- `/search`는 DB 기준 검색이다(KOPIS 실시간 아님). 공연명과 아티스트명(별칭·원어 표기 포함)으로 매치하고 종료된 공연은 제외한다. 매일 밤 KOPIS 동기화 주기만큼(최대 하루) 지연될 수 있어 타이핑마다 호출해도 외부 API를 쓰지 않는다. `/scan`의 후보 검색은 KOPIS 실시간 검색을 쓴다.

### 5.3 티켓 `/tickets`

| 메서드 | 경로 | 설명 |
|--------|------|------|
| POST | `/tickets` | 티켓 등록 (`concert_id` 또는 `kopis_id` 중 하나 필수) |
| POST | `/tickets/pass` | 2일권/3일권 등록(관람일마다 티켓을 만들어 묶음) |
| GET | `/tickets` | 내 티켓 목록 (`limit`/`offset` 선택, 기본 상한 200) |
| GET | `/tickets/{id}` | 티켓 상세 |
| PATCH | `/tickets/{id}` | 티켓 수정 |
| DELETE | `/tickets/{id}` | 티켓 삭제 (204) |
| POST | `/tickets/{id}/delivered` | 배송 전 티켓을 실물 스캔 없이 공연 전으로 전환 |
| GET | `/tickets/{id}/preview-tracks` | 티켓을 열 때 재생할 iTunes 30초 미리듣기 후보 |

```json
// POST /tickets
{
  "concert_id": "uuid",           // 또는 kopis_id
  "kopis_id": "PF123456",
  "delivery_date": "2030-05-15",  // 이하 모두 선택
  "awaiting_delivery": false,     // true면 배송 전 티켓으로 등록
  "ticketing_site": "YES24",
  "price": 150000,
  "seat_type": "VIP석",
  "attended_date": "2030-05-20"
}
```

- `status`는 자동 결정된다. 공연 종료 후 등록이면 `after_concert`, 아니면 `before_concert`다.
- 등록하면 배송일·공연 전날·공연 당일 알림이 자동 생성된다.
- `is_first_day`/`is_last_day`는 `attended_date`가 있고 `SOLO`이면서 여러 날짜 공연일 때만 자동 판정한다. 그 외에는 `null`이며 PATCH로 직접 지정할 수 있다. `attended_date`만 보내면 서버가 재판정하고, 둘을 함께 보내면 수동 값으로 취급한다.
- 목록은 공연 전 티켓이 먼저, 공연일이 가까운 순으로 정렬된다.

**티켓 기준 셋리스트·아티스트 보정**

| 메서드 | 경로 | 설명 |
|--------|------|------|
| GET | `/tickets/{id}/setlist` | 실제 셋리스트 (비어 있으면 빈 채로 응답하고 백그라운드로 한 번 더 채워봄) |
| PATCH | `/tickets/{id}/setlist` | 실제 셋리스트 수정 |
| GET | `/tickets/{id}/setlist/pre` | 예상 셋리스트 |
| PATCH | `/tickets/{id}/setlist/pre` | 예상 셋리스트 수정 |
| GET | `/tickets/{id}/setlist/pre/artist-candidates` | 예상 셋리가 빈 아티스트의 iTunes 후보 |
| GET | `/tickets/{id}/setlist/pre/anchor-candidates` | 곡 제목 검색으로 아티스트 후보 찾기 |
| POST | `/tickets/{id}/setlist/pre/anchor` | 고른 아티스트로 확정 후 예상 셋리 재생성 |
| GET | `/tickets/{id}/artist-identity/candidates` | 잘못 연결된 아티스트의 교체 후보 |
| POST | `/tickets/{id}/artist-identity` | 이 공연에서만 아티스트 연결 변경 |

**공연 일기·감상 메모 (LLM)**

| 메서드 | 경로 | 설명 |
|--------|------|------|
| POST | `/tickets/{id}/diary` | 한줄평 기반 일기 생성 요청 (202, 즉시 반환) |
| POST | `/tickets/{id}/blog-draft` | 감상 메모 저장 및 정리 요청 (202) |
| GET | `/tickets/{id}/blog-draft` | 정리본 조회 (요청한 적 없으면 `status=none`) |
| PUT | `/tickets/{id}/blog-draft/text` | 앱에서 고친 정리본 저장 |
| POST | `/tickets/{id}/diary-result` | LLM 서버 웹훅 |
| POST | `/tickets/{id}/blog-draft-result` | LLM 서버 웹훅 |

일기 생성은 자정 배치가 처리하므로 클라이언트가 `GET /tickets/{id}`를 폴링해 `diary`가 채워지는 것을 확인한다.

### 5.4 셋리스트 `/concerts/{concert_id}/setlist`

앱은 티켓 기준 `/tickets/{id}/setlist...`를 쓴다. 아래 공연 단위 경로 중 **쓰기 API는 관리자 키(`X-Admin-Key`)가 필요**하다. 게스트 계정만 있어도 공용 공연 데이터를 고칠 수 있던 문제를 막기 위해서다.

| 메서드 | 경로 | 권한 | 설명 |
|--------|------|------|------|
| GET | `/concerts/{id}/setlist` | 유저 | 실제 셋리스트 조회(여러 날 공연이면 `date` 쿼리 필수) |
| GET | `/concerts/{id}/setlist/search` | 유저 | Setlist.fm 후보 검색 |
| POST | `/concerts/{id}/setlist` | 관리자 | Setlist.fm ID로 저장 |
| PATCH | `/concerts/{id}/setlist` | 관리자 | 직접 수정 |
| GET | `/concerts/{id}/setlist/pre` | 유저 | 예상 셋리스트 조회 |
| POST | `/concerts/{id}/setlist/pre/generate` | 유저 | 예상 셋리스트 생성 |
| PATCH | `/concerts/{id}/setlist/pre` | 관리자 | 예상 셋리스트 수정 |

- 곡 항목은 `{ "name": "...", "encore": false, "artist": null }`이고, `artist`는 페스티벌에서 곡의 소속 아티스트를 표시한다(단독 공연은 `null`).
- 예상 셋리스트는 아티스트 과거 공연 데이터 기반의 확률 모델로 아티스트당 상위 20곡을 만든다. 페스티벌은 아티스트마다 20곡씩 `artist` 태그를 달아 생성하므로 프론트가 그룹핑해서 필요한 만큼만 잘라 쓴다.
- 실제 셋리스트 자동 백필: 공연 종료 후 14일간, 안 채워진 셋리스트를 매일 배치가 재시도한다(유저가 티켓을 등록한 공연만).

### 5.5 알림 `/notifications`

| 메서드 | 경로 | 설명 |
|--------|------|------|
| GET | `/notifications` | 목록 (`limit`/`offset` 선택, 기본 상한 200) |
| GET | `/notifications/unread-count` | 안 읽은 알림 수 |
| PATCH | `/notifications/read-all` | 전부 읽음 |
| PATCH | `/notifications/{id}/read` | 읽음 처리 |
| DELETE | `/notifications/{id}` | 삭제 (204) |

`type`: `day_before` | `concert_day` | `delivery_day` | `ticketing_day` | `new_concert`

### 5.6 소셜 `/social`

| 메서드 | 경로 | 설명 |
|--------|------|------|
| GET / PATCH | `/social/artists` | 팔로우 아티스트 조회 / 전체 교체 |
| GET / PATCH | `/social/concerts` | 찜 공연 조회 / 전체 교체 |
| GET | `/social/feed` | 뉴스피드(팔로우 아티스트의 새 공연) |
| PATCH | `/social/feed/{id}/read` | 뉴스피드 읽음 |

**폰 맞대기(일회용 친구 만남)**

| 메서드 | 경로 | 설명 |
|--------|------|------|
| POST | `/social/nearby/code` | BLE 광고 코드 발급 |
| POST | `/social/nearby/sightings` | 맞댐 판정 등록 |
| GET | `/social/nearby/match` | 상대 판정 도착 여부 폴링 |
| GET | `/social/connections/requests` | 확인 대기 중인 연결 요청 |
| POST | `/social/connections/requests/{id}/confirm` | 연결 요청 확인 |
| DELETE | `/social/connections/requests/{id}` | 연결 요청 거절 (204) |
| GET | `/social/connections/{peer_user_id}/card` | 연결 카드(연결 뒤 10분만 조회 가능) |

### 5.7 추천·검색·기타

| 메서드 | 경로 | 설명 |
|--------|------|------|
| GET | `/artists/search` | 아티스트 검색(팔로우용, DB 기준) |
| GET | `/recommendations/artists` | 아티스트 추천(팔로우·관람 이력 기반) |
| GET | `/recommendations/concerts` | 공연 추천(찜·티켓 인기도 기반) |
| GET | `/music-links/resolve` | 셋리스트 곡을 Spotify·YouTube 등 서비스별 링크로 변환(못 찾으면 `url=null`, 결과는 DB 캐싱) |
| GET | `/summary?period=6m` | 기간별 결산, `period`는 `6m` \| `1y` \| `all` |
| GET/PATCH | `/settings` | 설정 조회/수정(`show_predicted_setlist`, `notification_settings`) |
| PATCH | `/settings/fcm-token` | FCM 토큰 등록 |
| POST | `/upload/concert-photo` | 공연 사진 업로드, 썸네일(`thumbnail`) 선택 |
| GET | `/app-config/layout-weights` | 공연후 페이지 배치 가중치(인증 없음) |

- `show_predicted_setlist`는 조회를 막는 스위치가 아니라 프론트의 블러 처리 취향 값이다.
- 업로드는 이미지 최대 10MB이고, 반환된 URL을 `PATCH /tickets/{id}`의 `concert_photo_urls`에 추가한다.

### 5.8 웹훅 (LLM 서버 → 백엔드)

| 경로 | 설명 |
|------|------|
| `POST /concerts/{id}/crawl-result` | 예매처 크롤 분석 결과 |
| `POST /concerts/{id}/artist-result` | 공연명·포스터 기반 아티스트 추출 결과 |
| `POST /tickets/{id}/diary-result` | 공연 일기 결과 |
| `POST /tickets/{id}/blog-draft-result` | 감상 메모 정리 결과 |

### 5.9 관리자 `/admin`

`X-Admin-Key` 헤더로 보호된다. 관리자 웹 페이지(`static/admin*.html`)가 이 API를 쓰며, 서버에서는 admin 서브도메인을 `/admin`으로 프록시한다.

| 영역 | 주요 경로 |
|------|-----------|
| 공연 | `GET /admin/concerts`, `GET /admin/concerts/{id}` |
| 라인업·타임테이블 | `PUT /admin/concerts/{id}/lineup`, `PUT .../timetable`, `DELETE .../timetable/admin-edit` |
| 아티스트 표기 | `POST/PATCH/DELETE /admin/concerts/{id}/artist-name`, `.../artist-suggestion`, `.../group-membership`, `.../review`, `.../mark-festival` |
| 아티스트 연결 | `.../artist-identity/candidates`, `POST .../artist-identity`, `GET /admin/artist-identity-changes`, `POST .../{id}/revert` |
| 대표 아티스트 | `GET /admin/artists`, `GET /admin/artists/{id}`, 별칭·그룹 관계 추가/삭제, `GET/PATCH /admin/canonical-artist` |
| 사용자 | `GET /admin/users`, `DELETE /admin/users/{id}` |
| 크롤 대상 | `GET /admin/crawl-targets/yes24-melon`, `POST /admin/crawl-targets/{id}/screenshot` |

---

## 6. 주요 플로우

### 티켓 등록

```
1. 티켓 사진 촬영
   → POST /concerts/scan          (OCR + 공연 후보 검색)
2. 유저가 candidates 중 공연 선택
   → POST /tickets                (배송/공연 전날/공연 당일 알림 자동 생성)
3. (선택) 예상 셋리스트 확인
   → GET  /tickets/{id}/setlist/pre
```

### 공연 후 기록

```
1. 공연 사진 업로드
   → POST /upload/concert-photo   (여러 장 반복)
2. 티켓 정보 업데이트
   → PATCH /tickets/{id}          { concert_photo_urls, review, is_first_day, is_last_day }
3. 실제 셋리스트 확인
   → GET  /tickets/{id}/setlist
4. (선택) 한줄평 → 일기, 감상 메모 → 블로그 글 정리
   → POST /tickets/{id}/diary, POST /tickets/{id}/blog-draft
```

### 소셜·알림

```
1. 아티스트 팔로우 → PATCH /social/artists
2. 서버 배치가 KOPIS 신규 공연을 감지해 뉴스피드와 알림 자동 생성
3. 앱 실행 시 → GET /social/feed, GET /notifications
4. FCM 푸시: 공연 전날·당일 KST 09:00 발송(1분 간격 배치가 발송 대기 알림을 처리)
```

---

## 7. 정기 배치

`app/batch/scheduler.py`에서 등록한다. 스케줄러 시간대는 UTC라 아래는 KST 기준으로 환산한 값이다.

| 시각(KST) | 작업 |
|-----------|------|
| 1분 간격 | 발송 대기 푸시 알림 처리 |
| 00:00 | KOPIS 공연 동기화(신규 공연 감지·뉴스피드 생성) |
| 00:10 | 티켓 상태 자동 전환 (배송 전 → 공연 전/후, 공연 전 → 공연 후) |
| 00:12 | 종료된 공연의 찜 자동 해제 |
| 00:15 | 페스티벌 예매 링크 갱신 |
| 00:20 | 신규 아티스트 ListenBrainz 유사 아티스트 캐싱 |
| 00:40 | 종료 후 14일 이내 공연의 실제 셋리스트 백필 |
| 05:10 | 아티스트 정규화(MusicBrainz) 후 iTunes 미리듣기 캐시 워밍업 (정규화 단계는 현재 꺼짐, 워밍업만 동작) |
| 05:40 | 오래된 맞대기 판정·코드·만료 연결 요청 정리 |
| 05:45 | 만료·폐기된 리프레시 토큰 정리 |
| 05:50 | 공연 후 30일 지난 알림 정리 |
| 06:30 | MusicBrainz 장르·국가 동기화(결산 선호 장르 출처) |

꺼져 있는 배치(코드는 주석으로 보존): 예매처 크롤 재시도·페스티벌 라인업 재확인, LLM 배치 전체(전송·재시도·유휴 체크·pod 정지).

---

## 8. 티켓 status

| 값 | 의미 | 전환 |
|----|------|------|
| `before_delivery` | 배송 전 | 등록 시 `awaiting_delivery: true`로 보낸 티켓. `POST /tickets/{id}/delivered`로 수동 전환하거나, 전환 시점이 지나면 배치가 자동 전환 |
| `before_concert` | 공연 전 | 등록 시 자동 설정 |
| `after_concert` | 공연 후 | 관람일(없으면 공연 마지막 날) 다음날 KST 자정 이후, 매일 KST 00:10 배치로 자동 전환 |

---

## 9. 운영 메모

- DB 스키마 변경은 항상 Alembic 마이그레이션으로 한다(`alembic revision --autogenerate -m "..."` 후 내용 확인).
- 로그는 INFO 수준으로 stdout(journald)에 남는다. `httpx` 로그는 URL에 API 키가 섞일 수 있어 WARNING 이상만 출력한다.
- 예매처(티켓링크·YES24·멜론) 크롤링은 서버 IP가 차단되어 있어, 이 사이트들은 로컬에서 미리 크롤한 결과(`scripts/yes24_melon_local_crawl.py`)를 쓴다.
