import logging
import secrets
import time
from collections import defaultdict, deque
from uuid import UUID

from fastapi import Depends, Header, HTTPException, Request, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.database import get_db
from app.core.security import verify_token
from app.models.user import User
from app.services.auth import get_user_by_id
from app.services.apple_auth import ensure_apple_access

logger = logging.getLogger(__name__)

# 인증 관련 의존성 함수들
_bearer = HTTPBearer(auto_error=False)
_optional_bearer = HTTPBearer(auto_error=False)


# 로그인 필수 (카카오 유저 & 게스트 모두 허용)
async def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer),
    db: AsyncSession = Depends(get_db),
) -> User:

    if credentials is None:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="인증이 필요합니다.")

    # 토큰 검증 (401 Unauthorized)
    user_id = verify_token(credentials.credentials)
    if user_id is None:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="유효하지 않은 토큰입니다.")

    # 유저 검증 (401 Unauthorized)
    user = await get_user_by_id(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="존재하지 않는 유저입니다.")

    await ensure_apple_access(db, user)

    # 유저 조회만 한 읽기 트랜잭션을 닫아 연결을 풀에 돌려줌 - 안 닫으면 요청이 외부 API(OCR/KOPIS 등)를
    # 기다리는 내내 연결을 쥠. 아직 쓴 게 없어 안전, expire_on_commit=False라 user 객체도 그대로
    await db.commit()
    return user


# 비로그인 허용
async def get_optional_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(_optional_bearer),
    db: AsyncSession = Depends(get_db),
) -> User | None:
    
    # 토큰이 없는 경우 (비로그인)
    if credentials is None:
        return None

    # 토큰 검증
    user_id = verify_token(credentials.credentials)
    if user_id is None:
        return None

    # 유저 검증
    user = await get_user_by_id(db, user_id)
    if user is None:
        return None

    await ensure_apple_access(db, user)
    await db.commit()
    return user


# LLM팀 API Key 검증 (Bearer {LLM_EXTRACT_API_KEY})
async def verify_llm_api_key(
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer),
) -> None:
    if not settings.LLM_EXTRACT_API_KEY:
        logger.error("[LLM] 콜백 거부: 서버에 LLM_EXTRACT_API_KEY가 설정되지 않음")
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="LLM API 키가 설정되지 않았습니다.")
    if credentials is None or not secrets.compare_digest(credentials.credentials, settings.LLM_EXTRACT_API_KEY):
        # 키 값은 남기지 않음 - 헤더 누락과 불일치만 구분 (콜백이 전부 거부되는 상황을 "LLM이 안 보냄"과 구분)
        logger.warning(f"[LLM] 콜백 거부: API 키 {'헤더 없음' if credentials is None else '불일치'}")
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="유효하지 않은 API 키입니다.")


# 아티스트 정규화 관리자 페이지 API Key 검증 - Nginx Basic Auth(서브도메인)에만 기대지 않고
# 앱 레벨에서도 한 번 더 막음(메인 도메인으로 같은 라우트를 찔러도 뚫리지 않도록). Authorization
# 헤더는 Nginx Basic Auth가 이미 쓰고 있어서(Basic ...) 겹치면 거기서부터 401이 나므로,
# 별도 헤더(X-Admin-Key)를 씀
async def verify_admin_key(x_admin_key: str | None = Header(None)) -> None:
    if not settings.ADMIN_API_KEY:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="관리자 API 키가 설정되지 않았습니다.")
    if x_admin_key is None or not secrets.compare_digest(x_admin_key, settings.ADMIN_API_KEY):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="유효하지 않은 API 키입니다.")


# 유저별 요청 시각 기록 (인메모리 sliding window). 서버를 여러 인스턴스로 수평 확장하게 되면
# 인스턴스마다 따로 카운트되어 실효 한도가 늘어나므로, 그땐 Redis 등 공유 저장소로 옮겨야 함.
# 지금은 단일 EC2 인스턴스 배포라 인메모리로 충분
_rate_limit_hits: dict[str, deque[float]] = defaultdict(deque)

# 한 번 온 유저/IP 키가 영영 안 지워지지 않도록 주기적으로 오래된 키를 정리. 보관 기간은 가장 긴
# 한도 기간(1시간) - 그보다 오래된 기록은 어떤 한도 판단에도 안 쓰임
_RATE_LIMIT_RETENTION_SECONDS = 3600
_RATE_LIMIT_SWEEP_INTERVAL_SECONDS = 600
_last_rate_limit_sweep = 0.0


def _sweep_rate_limit_hits(now: float) -> None:
    global _last_rate_limit_sweep
    if now - _last_rate_limit_sweep < _RATE_LIMIT_SWEEP_INTERVAL_SECONDS:
        return
    _last_rate_limit_sweep = now
    cutoff = now - _RATE_LIMIT_RETENTION_SECONDS
    for key in [k for k, hits in _rate_limit_hits.items() if not hits or hits[-1] < cutoff]:
        del _rate_limit_hits[key]


def _check_rate_limit(key: str, max_calls: int, period_seconds: float) -> float:
    now = time.monotonic()
    _sweep_rate_limit_hits(now)
    hits = _rate_limit_hits[key]
    cutoff = now - period_seconds
    while hits and hits[0] < cutoff:
        hits.popleft()
    if len(hits) >= max_calls:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="요청이 너무 많습니다. 잠시 후 다시 시도해주세요.",
        )
    hits.append(now)
    return now


async def rate_limit_apple_login(request: Request):
    client_ip = request.client.host if request.client else "unknown"
    _check_rate_limit(f"apple_login:{client_ip}", max_calls=60, period_seconds=3600)


# 게스트 로그인(device_id) 브루트포스 방지: IP당 시간당 20회. 프론트 device_id는 uuid v4라 추측은
# 어렵지만, 무제한 시도와 게스트 계정 대량 생성은 막아야 함. IP 기준이라 여러 IP로 분산하면 우회됨.
# 서버 오류(5xx)로 끝난 요청은 횟수에서 뺌 - DB 장애 중 앱 재시도로 한도가 다 차 복구 뒤에도 막혔었음
async def rate_limit_guest_login(request: Request):
    client_ip = request.client.host if request.client else "unknown"
    key = f"guest_login:{client_ip}"
    hit = _check_rate_limit(key, max_calls=20, period_seconds=3600)
    try:
        yield
    except Exception as e:
        if not isinstance(e, HTTPException) or e.status_code >= 500:
            hits = _rate_limit_hits.get(key)
            if hits and hit in hits:
                hits.remove(hit)
        raise


# 티켓 스캔(Vision OCR, 비용 발생) 남용 방지: 유저당 시간당 200회. 프론트 카메라의 "정렬
# 인식"이 실제 문서 검출이 아니라 밝기/대비/흔들림만 보는 휴리스틱이라 오인식 자동촬영이
# 흔함 - 그런 오탐까지 포함한 순수 어뷰징 방지용 널널한 상한. 실제 티켓 스캔의 빡빡한
# 카운트는 record_meaningful_ticket_scan 참고
async def rate_limit_ticket_scan(current_user: User = Depends(get_current_user)) -> None:
    _check_rate_limit(f"scan:{current_user.id}", max_calls=200, period_seconds=3600)


_SCAN_COOLDOWN_SECONDS = 2.0


# 현재 미사용(scan_ticket에서 호출 주석처리) - 연속 등록을 막아서 해제
# 카메라 정렬 오판으로 몇 초 안에 여러 장이 자동 촬영·전송돼 Vision 요청이 수백 건 소진됐던 대응 - 시간당
# 상한으론 못 막아 직전 스캔과 간격이 짧으면 빈 결과 반환(True=쿨다운 중, 매 호출마다 마지막 시각 갱신)
def is_within_scan_cooldown(user_id: UUID) -> bool:
    key = f"scan_cooldown:{user_id}"
    now = time.monotonic()
    _sweep_rate_limit_hits(now)
    hits = _rate_limit_hits[key]
    cutoff = now - _SCAN_COOLDOWN_SECONDS
    while hits and hits[0] < cutoff:
        hits.popleft()
    was_within_cooldown = len(hits) > 0
    hits.append(now)
    return was_within_cooldown


# OCR 결과가 실제로 티켓 정보를 하나라도 뽑아냈을 때만 호출 - 카메라가 티켓이 아닌
# 사물(책/벽/손 등)을 오인식해서 촬영한 빈 스캔은 이 한도를 깎아먹지 않도록, 진짜
# 스캔 시도에 대해서만 세는 별도의 한도. 티켓 여러 장 한번에 등록하는 경우를 위해 10 -> 100회로 완화
def record_meaningful_ticket_scan(user_id: UUID) -> None:
    _check_rate_limit(f"scan_meaningful:{user_id}", max_calls=100, period_seconds=3600)


# 이미지 업로드(S3 비용) 남용 방지: 유저당 시간당 200회. 공연 후 사진 일괄 배치 업로드를 감안해 널널하게 잡음
async def rate_limit_upload(current_user: User = Depends(get_current_user)) -> None:
    _check_rate_limit(f"upload:{current_user.id}", max_calls=200, period_seconds=3600)


_MAX_UPLOAD_BYTES = 10 * 1024 * 1024  # 파일당 10MB


# Content-Length(요청 전체 크기)로 다운로드 전 사전 거절 - 파일이 여러 개면 그 합이라 파일 수만큼 허용.
# 숫자가 아닌 헤더 값은 검사만 건너뜀(본문을 읽는 쪽의 파일별 한도가 어차피 막음)
def reject_oversized_request(request: Request, file_count: int = 1) -> None:
    content_length = request.headers.get("content-length")
    if content_length and content_length.isdigit() and int(content_length) > _MAX_UPLOAD_BYTES * file_count:
        raise HTTPException(status_code=413, detail="이미지 크기는 10MB를 초과할 수 없습니다.")


# 음악 링크 외부 조회(캐시 미스) 남용 방지: 유저당 시간당 30회. YouTube 검색이 1회 100 units라
# 곡명을 바꿔가며 부르면 하루 할당량이 금방 바닥남. 넘으면 False(호출부가 url=None으로 응답)
def allow_music_link_lookup(user_id: UUID) -> bool:
    try:
        _check_rate_limit(f"music_link:{user_id}", max_calls=30, period_seconds=3600)
    except HTTPException:
        return False
    return True


# 맞대기 판정 등록 남용 방지: 유저당 시간당 300회. 판정마다 행이 쌓임 - 오프라인 때 모아둔 판정을
# 한꺼번에 올리는 경우를 감안해 널널하게 잡음
async def rate_limit_nearby_sighting(current_user: User = Depends(get_current_user)) -> None:
    _check_rate_limit(f"nearby_sighting:{current_user.id}", max_calls=300, period_seconds=3600)


# 일기 생성(LLM 호출, 비용 발생) 남용 방지: 유저당 시간당 10회
async def rate_limit_diary_generation(current_user: User = Depends(get_current_user)) -> None:
    _check_rate_limit(f"diary:{current_user.id}", max_calls=10, period_seconds=3600)


# 블로그 초안 요청(밤 배치 LLM 호출, 비용 발생) 남용 방지: 유저당 시간당 10회 - 다시 요청하면 덮어써서
# 배치 전송량은 티켓 수를 안 넘지만, 요청 자체를 반복하는 걸 막음
async def rate_limit_blog_draft(current_user: User = Depends(get_current_user)) -> None:
    _check_rate_limit(f"blog_draft:{current_user.id}", max_calls=10, period_seconds=3600)
