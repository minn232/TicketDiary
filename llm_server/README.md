# TicketDiary LLM 서버

백엔드가 보낸 작업(포스터·크롤 스크린샷 분석, 아티스트 추출, 블로그 초안 생성)을 vLLM에 올린 비전-언어 모델(Qwen2.5-VL-7B)로 처리하고, 결과를 백엔드 웹훅으로 돌려주는 FastAPI 서버입니다. 추론은 GPU 서버(RunPod)에서 돌아가며, 현재 LLM 연동은 비용 때문에 꺼져 있습니다(백엔드 `scheduler.py`에서 배치만 주석 처리).

## 동작 방식

```
백엔드 ──(배열 JSON, API 키)──▶ 이 서버 ──▶ 즉시 202 응답
                                  │
                                  └─ 백그라운드: vLLM 호출 ──▶ 결과를 백엔드 웹훅으로 전송
```

- 요청은 즉시 202를 돌려주고 처리는 백그라운드에서 합니다. 건당 처리에 몇 분이 걸려도 요청이 타임아웃되지 않습니다.
- 백엔드가 보낸 API 키를 검증하고, 콜백을 보낼 때도 같은 키를 헤더에 담습니다.
- 콜백까지 성공한 항목은 로컬 SQLite(`processed_ids.sqlite3`)에 기록해 같은 항목이 다시 오면 건너뜁니다. 처리 중 실패한 항목은 기록되지 않아 백엔드가 다음 배치에서 다시 보냅니다.
- 모델 호출은 스레드풀에서 하고, 작업 종류별 동시 실행 수를 세마포어로 제한합니다.

## 엔드포인트

| 메서드·경로 | 용도 | 응답 |
|-------------|------|------|
| `POST /crawl-analyze` | 예매 페이지 스크린샷에서 타임테이블·가격·배송일·아티스트 추출 | 202 |
| `POST /artist-extract` | 포스터에서 아티스트와 공연 유형(SOLO/FESTIVAL) 추출 | 202 |
| `POST /blog-draft/async` | 블로그 초안 생성(밤 배치용). 결과는 `POST {BACKEND}/tickets/{ticket_id}/blog-draft-result`로 전송 | 202 |
| `POST /blog-draft` | 블로그 초안 동기 생성(수동 테스트용, 100초 넘으면 Cloudflare가 524로 끊음) | 200 |
| `GET /health` | 상태 확인(인증 없음) | 200 |

`/diary-generate`는 블로그 초안으로 대체되어 주석 처리되어 있습니다. 요청 바디는 객체가 아니라 JSON 배열이고(`/blog-draft`는 단일 객체), 필드 정의는 `schemas.py`에 있습니다. `/health`를 제외한 모든 요청은 `Authorization: Bearer <LLM_EXTRACT_API_KEY>`가 필요합니다.

## 코드 구조

| 파일 | 역할 |
|------|------|
| `main.py` | 라우트, 백그라운드 처리, 동시성 제한 |
| `auth.py`, `callback.py`, `dedup.py` | API 키 검증, 백엔드 콜백 전송, 중복 처리 방지 |
| `config.py`, `schemas.py` | 환경변수, 요청 스키마 |
| `inference.py` | 작업별 추론 진입점 |
| `extract_poster.py`, `schema.py`, `prompts.py` | 포스터·스크린샷 정보 추출 프롬프트와 JSON 스키마 |
| `extract_artist.py` | 아티스트명 전용 추출(공연 유형 포함) |
| `blog_draft.py` | 블로그 초안 생성과 문체 후처리 |
| `normalize.py` | 모델 출력을 백엔드가 받는 형태로 정리 |
| `few_shot_examples/` | 프롬프트에 쓰는 예시 포스터 |
| `test_*.py`, `wip_1021/` | 수동 테스트·실험 스크립트 |

## 실행

```bash
pip install -r requirements.txt
# .env를 만들고 아래 환경변수를 채웁니다
uvicorn main:app --host 0.0.0.0 --port 8002
```

vLLM(OpenAI 호환 서버)을 같은 인스턴스에서 8000번으로 띄웁니다. 이 래퍼는 **8002번**을 씁니다(8001번은 인스턴스의 nginx 프록시가 예약). 프로세스는 이 하나뿐이고 별도 중계 서버는 없습니다.

### 환경변수 (`.env`)

| 변수 | 설명 | 기본값 |
|------|------|--------|
| `LLM_EXTRACT_API_KEY` | 백엔드와 공유하는 키(요청 검증·콜백 인증). **필수** | |
| `BACKEND_BASE_URL` | 콜백을 보낼 백엔드 주소(끝에 `/` 없이) | `https://ticket-diary.com/api/v1` |
| `VLLM_BASE_URL` | vLLM 서버 주소 | `http://localhost:8000/v1` |
| `VLLM_API_KEY` | vLLM 키(임의 문자열) | `EMPTY` |
| `CALLBACK_TIMEOUT_SECONDS` | 콜백 타임아웃 | `30` |
| `DEDUP_DB_PATH` | 처리 완료 기록 SQLite 경로 | `./processed_ids.sqlite3` |
| `CRAWL_BATCH_CONCURRENCY` | 크롤 분석 동시 처리 수 | `5` |
| `ARTIST_BATCH_CONCURRENCY` | 아티스트 추출 동시 처리 수 | `30` |
| `BLOG_DRAFT_CONCURRENCY` | 블로그 초안 동시 처리 수 | `3` |

동시 처리 수는 모두 같은 GPU를 나눠 쓰므로 합산된 부하를 고려해 낮게 시작해서 올립니다. 너무 높으면 vLLM이 메모리 부족으로 죽을 수 있고, GPU 메모리 24GB급에서는 일부 큰 포스터에서 실패한 적이 있으니 pod을 띄운 뒤 GPU 종류부터 확인하세요.

## 네트워크

백엔드가 `https://llm.ticket-diary.com`으로 이 서버에 접근합니다. Cloudflare Tunnel(`cloudflared`)로 연결하므로 인스턴스 IP가 바뀌어도 그 인스턴스에서 `cloudflared`만 다시 띄우면 됩니다.

## 로컬 동작 확인

vLLM 없이도 라우팅과 인증은 확인할 수 있습니다.

```bash
curl -X POST http://localhost:8002/crawl-analyze \
  -H "Authorization: Bearer <LLM_EXTRACT_API_KEY>" \
  -H "Content-Type: application/json" \
  -d '[{"concert_id": "test-1", "concert_name": "테스트 공연", "screenshot_url": "https://example.com/a.png"}]'
```

202가 바로 오면 정상입니다. vLLM이 연결되지 않았다면 추론 단계에서만 실패 로그가 남습니다(백그라운드 처리). 실제 추출 결과는 진짜 이미지 URL로 보내 확인합니다.

## 참고

- `extract_poster.py`, `schema.py`는 LLM 담당이 관리하는 원본과 파일명을 같게 유지합니다. 로직을 고칠 때는 원본을 고치고 다시 옮겨야 두 곳이 어긋나지 않습니다.
- 모델 출력 형태가 조금 달라도 `normalize.py`가 필드를 맞춰 줍니다. 예외가 나면 로그만 남기고 다음 배치에서 재시도됩니다.
