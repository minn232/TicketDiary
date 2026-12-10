import asyncio
import difflib
import logging
import re
import unicodedata
from contextlib import asynccontextmanager
from datetime import datetime, date, timedelta, timezone
from xml.etree import ElementTree as ET

import httpx
from fastapi import HTTPException
from sqlalchemy import func, select, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.database import AsyncSessionLocal
from app.models.concert import Concert, EventType
from app.models.social import ArtistFollow, NewsFeed
from app.services.artist_matching import get_known_artist_names, normalize_artist_names
from app.services.artist_normalization import expand_follow_index_with_group_relations
from app.services.notification import schedule_new_concert_notifications
from app.services.site_aliases import find_site_key
from app.services.text_utils import min_len_ok

logger = logging.getLogger(__name__)

# KOPIS Open API 이용제한 공식 정책: IP당 초당 10회 초과 호출 시 서비스 중지됨
# 안전마진을 두고 초당 약 2.8회로 제한 (list/detail 등 KOPIS로 나가는 모든 요청에 공통 적용)
_KOPIS_MIN_REQUEST_INTERVAL = 0.35
_kopis_request_lock = asyncio.Lock()
_kopis_last_request_at = 0.0


# KOPIS로 나가는 모든 HTTP 요청 직전에 호출 -> IP당 초당 10회 제한을 넘지 않도록 간격 보장
async def throttle_kopis_request() -> None:
    global _kopis_last_request_at
    async with _kopis_request_lock:
        loop = asyncio.get_event_loop()
        now = loop.time()
        wait = _kopis_last_request_at + _KOPIS_MIN_REQUEST_INTERVAL - now
        if wait > 0:
            await asyncio.sleep(wait)
        _kopis_last_request_at = loop.time()


# KOPIS 방화벽은 정상 검색어도 무작위로 400(Request Blocked)을 돌려줌(서버에서 같은 검색어 반복 시
# 약 30%) - 한 번 막힌 걸 실패로 처리하면 스캔 장소+날짜 검색이 통째로 빠짐. 잠깐 쉬고 재시도
_KOPIS_BLOCKED_RETRIES = 2
_KOPIS_BLOCKED_RETRY_DELAY = 0.5


async def _kopis_get(client: httpx.AsyncClient, path: str, params: dict) -> httpx.Response:
    for attempt in range(_KOPIS_BLOCKED_RETRIES + 1):
        await throttle_kopis_request()
        response = await client.get(f"{settings.KOPIS_BASE_URL}/{path}", params=params)
        if response.status_code != 400 or attempt == _KOPIS_BLOCKED_RETRIES:
            return response
        await asyncio.sleep(_KOPIS_BLOCKED_RETRY_DELAY)
    return response


# client가 주어지면 그대로 재사용(연결 재사용으로 매 호출마다 새 TCP/TLS 핸드셰이크 방지),
# 없으면 이 스코프에서만 쓸 임시 client를 새로 만듦 - 여러 후보를 순차 조회하는 상위 호출부
# (search_concerts_multi 등)가 client 하나를 만들어 하위 함수들에 공유시키기 위한 헬퍼
@asynccontextmanager
async def _kopis_client(client: httpx.AsyncClient | None):
    if client is not None:
        yield client
    else:
        async with httpx.AsyncClient(timeout=10.0) as new_client:
            yield new_client


_DATE_FMT = "%Y.%m.%d"

_FESTIVAL_KEYWORDS = [
    "festival", "fest", "페스티벌", "페스", "뮤직페스",
]


# 공연명 기반 단독 공연 / 페스티벌 분류
def _classify_event_type(name: str) -> str:
    lower = name.lower()
    if any(kw in lower for kw in _FESTIVAL_KEYWORDS):
        return "FESTIVAL"
    return "SOLO"


# 공연 기간 파싱 ("YYYY.MM.DD" -> datetime)
def _parse_date(s: str) -> datetime:
    return datetime.strptime(s.strip(), _DATE_FMT).replace(tzinfo=timezone.utc)


# KOPIS poster 필드가 스킴 없이 옴 ("www.kopis.or.kr/upload/...") - 그대로 저장하면 절대
# URL이 아니라서 requests/PIL 등 외부 소비자가 로컬 파일 경로로 오인해 실패함(LLM팀
# 포스터 추출 파이프라인에서 실제로 FileNotFoundError로 확인됨). https://를 붙여 보정
def _normalize_poster_url(url: str | None) -> str | None:
    if not url:
        return None
    url = url.strip()
    if not url:
        return None
    if url.startswith("http://") or url.startswith("https://"):
        return url
    if url.startswith("//"):
        return f"https:{url}"
    return f"https://{url}"


_TIME_RE = re.compile(r"(\d{1,2}):(\d{2})")


# 공연시간 안내 파싱 ("월~금 20:00 / 토 15:00,19:00" -> None, "화~금 19:30" -> "19:30")
# 요일/회차별로 시간이 여러 개 섞여 있으면 대표값을 하나로 정할 수 없으므로 모호한 경우 None 반환
def _parse_start_time(dtguidance: str) -> str | None:
    times = {f"{int(h):02d}:{m}" for h, m in _TIME_RE.findall(dtguidance)}
    return times.pop() if len(times) == 1 else None


# 가격 파싱 ("VIP석 150,000원, R석 110,000원" -> [{"seat_type": "VIP석", "price": 150000}])
def _parse_price(text: str) -> list[dict] | None:
    prices = []
    for match in re.finditer(r"([^\s,]+)\s+([\d,]+)원", text):
        prices.append({
            "seat_type": match.group(1),
            "price": int(match.group(2).replace(",", "")),
        })
    return prices or None


# 아티스트 파싱 (KOPIS 출연진(prfcast) 필드는 콤마로 구분된 이름 목록이며, 목록이 길면 마지막
# 항목에 "등"을 붙여 생략을 표시함 -> 이름이 아니므로 제거) ("김가은, 우리라, 이정민 등" -> ["김가은", "우리라", "이정민"])
def _parse_artists(prfcast: str) -> list[str]:
    names = [a.strip() for a in prfcast.split(",") if a.strip()]
    if names and names[-1].endswith(" 등"):
        names[-1] = names[-1][: -len(" 등")].strip()
    return [n for n in names if n]


# concert 정보 DB upsert
async def _upsert_concert(
    db: AsyncSession, data: dict, known_artist_names: set[str] | None = None
) -> Concert:
    if data.get("artist_name"):
        if known_artist_names is None:
            known_artist_names = await get_known_artist_names(db)
        data["artist_name"] = normalize_artist_names(data["artist_name"], known_artist_names)

    select_concert = select(Concert).where(Concert.kopis_id == data["kopis_id"])
    concert = (await db.execute(select_concert)).scalar_one_or_none()

    # 공연이 없으면 새로 생성. 스캔/검색/자정 배치가 같은 공연을 동시에 넣을 수 있어 충돌은
    # 무시하고 다시 조회 - 다른 요청이 먼저 넣었으면 아래에서 그 행을 덮어씀
    if concert is None:
        inserted = await db.execute(
            pg_insert(Concert)
            .values(**data)
            .on_conflict_do_nothing(index_elements=["kopis_id"])
            .returning(Concert.id)
        )
        is_new = inserted.scalar_one_or_none() is not None
        concert = (await db.execute(select_concert)).scalar_one()
        if is_new:
            return concert

    # 공연이 있으면 덮어쓰기
    for key, value in data.items():
        existing = getattr(concert, key, None)
        # 빈 배열로 기존 데이터 덮어쓰기 방지
        if isinstance(value, list) and not value and existing:
            continue
        # 공연명 추측(SOLO)이 아티스트 수/LLM으로 승격된 FESTIVAL을 되돌리지 않게 함(강등 안 함 원칙)
        if key == "event_type" and existing == EventType.FESTIVAL.value:
            continue
        # 이미 채워진 아티스트는 KOPIS 출연진(본명/멤버명 위주)으로 되돌리지 않음 - LLM/정규화/검수 결과가
        # 상세 조회(공연 화면 열기, 스캔 후보) 한 번에 덮어써지고 검수 표시만 남았었음
        if key == "artist_name" and existing:
            continue
        if value is not None:
            setattr(concert, key, value)

    return concert


# KOPIS 공연 목록 API 호출 + 파싱 + DB upsert 공통 로직 (검색 파라미터만 다르게 받음)
async def _fetch_and_upsert_concerts(
    db: AsyncSession, extra_params: dict, client: httpx.AsyncClient | None = None
) -> list[Concert]:
    today = date.today()
    params = {
        "service": settings.KOPIS_API_KEY,
        "stdate": today.strftime("%Y%m%d"),
        "eddate": (today + timedelta(days=365)).strftime("%Y%m%d"),
        "rows": 50,
        "cpage": 1,
        **extra_params,
    }

    async with _kopis_client(client) as c:
        response = await _kopis_get(c, "pblprfr", params)

    if response.status_code != 200:
        raise HTTPException(status_code=502, detail="KOPIS API 호출에 실패했습니다.")

    root = ET.fromstring(response.content)
    kopis_ids: list[str] = []

    for elem in root.findall("db"):
        kopis_id = (elem.findtext("mt20id") or "").strip()
        start_raw = (elem.findtext("prfpdfrom") or "").strip()
        end_raw = (elem.findtext("prfpdto") or "").strip()

        if not kopis_id or not start_raw or not end_raw:
            continue

        # 요청 파라미터로는 KOPIS가 장르를 걸러주지 않으므로(뮤지컬/연극 등이 섞여 들어옴)
        # 목록/검색 계열 API 전부 여기서 공통으로 클라이언트 사이드 필터링
        genre_name = elem.findtext("genrenm") or ""
        if not _is_allowed_genre(genre_name):
            continue

        name = elem.findtext("prfnm") or ""
        data = {
            "kopis_id": kopis_id,
            "name": name,
            "artist_name": [],
            "venue": elem.findtext("fcltynm") or None,
            "start_date": _parse_date(start_raw),
            "end_date": _parse_date(end_raw),
            "genre": [g for g in [genre_name] if g],
            "poster_url": _normalize_poster_url(elem.findtext("poster")),
            "event_type": _classify_event_type(name),
        }
        await _upsert_concert(db, data)
        kopis_ids.append(kopis_id)

    if not kopis_ids:
        return []

    await db.commit()

    result = await db.execute(
        select(Concert).where(Concert.kopis_id.in_(kopis_ids))
    )
    return list(result.scalars().all())


# KOPIS 공연 검색 단일 호출 (keyword 그대로 사용)
async def _search_concerts_once(
    db: AsyncSession,
    keyword: str,
    start_date: date | None,
    end_date: date | None,
    client: httpx.AsyncClient | None = None,
) -> list[Concert]:
    today = date.today()
    return await _fetch_and_upsert_concerts(
        db,
        {
            # start_date 미지정 시 오늘부터로 제한 -> 종료된 공연은 검색되지 않음(찜 대상은 항상 예정 공연)
            # OCR 스캔 매칭(search_concerts_multi)은 항상 명시적 start_date를 넘기므로 이 기본값의 영향을 받지 않음
            "stdate": (start_date or today).strftime("%Y%m%d"),
            "eddate": (end_date or today + timedelta(days=365)).strftime("%Y%m%d"),
            "shprfnm": keyword,
        },
        client=client,
    )


# 티켓엔 영문으로 찍히지만 KOPIS 시설명은 한글인 공연장 표기 - 영문 그대로면 시설 검색이 일반 단어
# ("LIVE HALL")로 줄어들다 엉뚱한 시설(세티 라이브홀)에 걸려서 한글 표기로 바꾼 후보를 먼저 시도
_VENUE_ALIASES = [
    (re.compile(r"yes\s*24", re.IGNORECASE), "예스24"),
    (re.compile(r"live\s*hall", re.IGNORECASE), "라이브홀"),
    (re.compile(r"wonder\s*rock\s*hall", re.IGNORECASE), "원더로크홀"),
    # 올림픽공원 안 공연장은 KOPIS 시설명이 "올림픽공원"이고 공연장명은 괄호 안("올림픽공원 (KSPO DOME(체조경기장))")
    # 이라 "KSPO DOME"으로는 시설 검색이 안 됨 - 줄이다 "DOME"으로 엉뚱한 시설에 걸린 적 있음(잔나비)
    (
        re.compile(
            r"(?<!올림픽공원 )(?<!올림픽공원)(KSPO\s*DOME|(?:올림픽\s*)?체조\s*경기장|올림픽\s*홀|핸드볼\s*경기장)",
            re.IGNORECASE,
        ),
        r"올림픽공원 \1",
    ),
]

# 공연장 이름에 흔히 붙는 일반 단어 - 이것만 남은 후보로 시설을 검색하거나, 이것만 겹친다고 같은
# 장소로 보면 "YES24 LIVE HALL"이 "SETI LIVE HALL"과 같은 장소로 잡힘
_GENERIC_VENUE_WORDS_RE = re.compile(
    r"live|hall|stage|arena|theater|dome|라이브|홀|스테이지|아레나|극장|공연장|돔", re.IGNORECASE
)


def _apply_venue_aliases(location: str) -> str:
    for pattern, replacement in _VENUE_ALIASES:
        location = pattern.sub(replacement, location)
    return location


def _is_generic_venue_name(name: str) -> bool:
    return not _GENERIC_VENUE_WORDS_RE.sub("", re.sub(r"[^\w가-힣]", "", name))


# OCR 공연장 텍스트와 KOPIS fcltynm이 실질적으로 같은 장소인지 확인 (공백/기호 무시, 4글자 이상의
# 최장 공통 부분열 기준). 완전 포함(substring)만 보면 "잠실실내체육관"(OCR) vs "잠실종합운동장
# (실내체육관)"(KOPIS)처럼 중간에 다른 단어가 낀 같은 장소를 다르다고 오판하므로 이렇게 완화함.
# 겹치는 부분이 "LIVEHALL"처럼 일반 단어뿐이면 같은 장소로 보지 않음
def _venue_overlaps(a: str, b: str) -> bool:
    a_norm = re.sub(r"[^\w가-힣]", "", _apply_venue_aliases(a))
    b_norm = re.sub(r"[^\w가-힣]", "", _apply_venue_aliases(b))
    if not a_norm or not b_norm:
        return False
    if a_norm in b_norm or b_norm in a_norm:
        return not _is_generic_venue_name(a_norm if len(a_norm) <= len(b_norm) else b_norm)
    match = difflib.SequenceMatcher(None, a_norm, b_norm).find_longest_match(0, len(a_norm), 0, len(b_norm))
    return match.size >= 4 and not _is_generic_venue_name(a_norm[match.a:match.a + match.size])


# OCR 공연장 텍스트로 KOPIS 시설 검색(/prfplc) 후보를 순서대로 생성 - "인터파크 유니플렉스 2관"보다 "유니플렉스"
# 같은 본체 이름만 걸리는 경우가 많아 숫자 붙은 세부관(N관/N홀) 제거 + 접미사 순서대로 시도("세종문화회관"처럼
# 숫자 없는 관/홀은 그대로). 영문 표기는 한글로 바꾼 후보부터(_VENUE_ALIASES)
def _venue_candidates(location: str) -> list[str]:
    location = location.strip()
    if not location:
        return []
    aliased = _apply_venue_aliases(location)
    candidates: list[str] = []
    for loc in ([aliased] if aliased != location else []) + [location]:
        for c in _venue_candidates_of(loc):
            if c not in candidates and not _is_generic_venue_name(c):
                candidates.append(c)
    return candidates


def _venue_candidates_of(location: str) -> list[str]:
    candidates = [location]
    stripped = re.sub(r"\s*\d+\s*(관|홀|층|실)$", "", location).strip()
    if stripped and stripped not in candidates:
        candidates.append(stripped)
    words = (stripped or location).split()
    for i in range(1, len(words)):
        w = " ".join(words[i:])
        if w not in candidates:
            candidates.append(w)
    # "일산 킨텍스 제1전시장"처럼 시설 본체 이름이 가운데 끼어 있으면 접미사로는 안 걸려서 단어 단위로도 시도
    # (2글자 이하는 "일산"처럼 지역명이라 엉뚱한 시설에 걸릴 수 있어 제외)
    for w in words:
        if len(w) >= 3 and w not in candidates:
            candidates.append(w)
    return candidates


# 공연장 후보명을 순서대로 시도해서 KOPIS 시설 코드(mt10id)를 반환 (실패 시 None)
async def _resolve_venue_facility_code(
    venue_candidates: list[str], client: httpx.AsyncClient | None = None
) -> str | None:
    async with _kopis_client(client) as c:
        for name in venue_candidates:
            if not name or len(name) < 2:
                continue
            response = await _kopis_get(
                c, "prfplc", {"service": settings.KOPIS_API_KEY, "shprfnmfct": name, "rows": 10, "cpage": 1}
            )
            if response.status_code != 200:
                continue
            root = ET.fromstring(response.content)
            # 부분일치 검색이라 "킨텍스"가 "뽀로로파크 [킨텍스]"부터 돌려주기도 함 - 이름이 정확히 같은
            # 시설을 우선하고, 없으면 기존처럼 첫 결과
            facilities = [
                ((elem.findtext("fcltynm") or "").strip(), (elem.findtext("mt10id") or "").strip())
                for elem in root.findall("db")
            ]
            facilities = [(fname, code) for fname, code in facilities if code]
            if not facilities:
                continue
            return next((code for fname, code in facilities if fname == name), facilities[0][1])
    return None


# start_date~end_date 구간의 중간값(=OCR로 뽑은 실제 공연일 추정치) 계산 (구간이 없으면 None)
def _midpoint(start_date: date | None, end_date: date | None) -> date | None:
    if not (start_date and end_date):
        return None
    return start_date + (end_date - start_date) / 2


# 공연장 + 날짜만으로 공연 검색 (제목 후보가 전부 실패했을 때의 최후 수단, 혹은 유저가 후보 목록에서
# 원하는 걸 못 찾았을 때의 재검색용). 장소+날짜 조합은 보통 1~2건으로 좁혀지는 강한 필터라
# 제목 표기가 KOPIS 등록명과 완전히 달라도(예: 부제만 있거나 조사가 붙어 분리 안 되는 경우) 찾아낼 수 있음
async def search_concerts_by_venue(
    db: AsyncSession,
    location: str,
    start_date: date | None = None,
    end_date: date | None = None,
    client: httpx.AsyncClient | None = None,
) -> list[Concert]:
    venue_candidates = _venue_candidates(location)
    if not venue_candidates:
        return []

    async with _kopis_client(client) as c:
        facility_code = await _resolve_venue_facility_code(venue_candidates, client=c)
        if not facility_code:
            return []

        today = date.today()
        concerts = await _fetch_and_upsert_concerts(
            db,
            {
                "stdate": (start_date or today - timedelta(days=30)).strftime("%Y%m%d"),
                "eddate": (end_date or today + timedelta(days=30)).strftime("%Y%m%d"),
                "prfplccd": facility_code,
                "rows": 30,
            },
            client=c,
        )

    target_date = _midpoint(start_date, end_date)
    if target_date is not None:
        concerts = _sort_by_date_match(concerts, target_date, location)
    return concerts


# start_date~end_date 구간의 중간값(=OCR로 뽑은 실제 공연일 추정치)과 가장 가깝게 겹치는 공연이
# 후보 목록 앞쪽에 오도록 정렬. 날짜가 동률이면 OCR 공연장 텍스트와 겹치는 공연을 우선함
# (동명이인/유사 제목 + 여러 도시 투어로 여러 건이 잡혔을 때 정확한 회차를 우선 노출)
def _sort_by_date_match(
    concerts: list[Concert], target_date: date, target_venue: str | None = None
) -> list[Concert]:
    def _key(c: Concert):
        start = c.start_date.date()
        end = c.end_date.date()
        contains = start <= target_date <= end
        distance = min(abs((start - target_date).days), abs((end - target_date).days))
        venue_match = 0 if target_venue and c.venue and _venue_overlaps(target_venue, c.venue) else 1
        return (0 if contains else 1, distance, venue_match)

    return sorted(concerts, key=_key)


# 검색 결과가 OCR로 뽑은 날짜와 겹치는지 확인(이미 받아온 start_date/end_date로 교차검증).
# 장소는 확신 조건으로 안 씀 - KOPIS 목록 검색의 fcltynm은 "잠실종합운동장"처럼 상위 시설명만
# 주는 경우가 많아, OCR의 "잠실실내체육관" 같은 구체적 표기와는 같은 장소여도 텍스트가 안
# 겹칠 수 있음. tie-break 용도로만 사용
def _is_confident_match(concert: Concert, target_date: date) -> bool:
    return concert.start_date.date() <= target_date <= concert.end_date.date()


# KOPIS 공연 검색 (keyword, start_date, end_date -> Concert 목록 + DB upsert)
# 결과 없으면 keyword 끝 단어를 하나씩 줄여 재시도 (최소 1단어까지 - 보통 맨 앞 단어가 아티스트명이라
# 나머지 문구가 KOPIS 등록명과 표기/구두점이 달라도 아티스트명만으로는 후보 목록에 걸리는 경우가 많음)
# 결과가 나온(축소된) 검색어도 함께 반환 - search_concerts_multi가 후보 간 비교에 씀
async def _search_concerts_matched(
    db: AsyncSession,
    keyword: str,
    start_date: date | None = None,
    end_date: date | None = None,
    venue: str | None = None,
    client: httpx.AsyncClient | None = None,
    min_specificity: int = 0,
) -> tuple[str | None, list[Concert]]:
    words = keyword.split()
    # "2025 렛츠락 페스티벌"처럼 맨 앞이 연도면 끝단어 축소로는 절대 못 떼어내고 "2025"만 남을 수 있는데,
    # 연도 하나는 너무 광범위해서 무관한 결과가 대량으로 걸림 -> 실제 식별력 있는 뒷부분을 위해 미리 제거
    if len(words) > 1 and re.fullmatch(r"(19|20)\d{2}", words[0]):
        words = words[1:]
    min_words = min(1, len(words))
    target_date = _midpoint(start_date, end_date)
    last_error: HTTPException | None = None
    any_succeeded = False
    for end in range(len(words), min_words - 1, -1):
        q = " ".join(words[:end])
        # 이미 찾은 결과보다 구체적이지 않은 검색어는 이겨도 못 쓰므로 더 줄이지 않고 멈춤(search_concerts_multi 참고)
        if _query_specificity(q) <= min_specificity:
            break
        # 축소 도중 연도 하나만 남는 경우도 방어적으로 건너뜀 (위 처리로 보통 발생하지 않지만 안전장치)
        if re.fullmatch(r"(19|20)\d{2}", q):
            continue
        # 너무 짧은 단어까지 줄어들면 KOPIS 부분일치 특성상 무관한 결과가 대량으로 걸림
        # (예: 로마자 아티스트명이 "HA/HYUN/SANG"처럼 쪼개진 경우 "HA"만으로는 식별력이 없음.
        # 한글은 2글자도 유의미한 경우가 많아 예외로 허용, 예: "빨래")
        if not min_len_ok(q):
            continue
        # 특정 검색어만 KOPIS 방화벽(400 Request Blocked, 예: " - " 포함)에 막히기도 하므로 건너뛰고 계속 진행
        # (시도한 검색어가 전부 실패하면 아래서 다시 던짐)
        try:
            concerts = await _search_concerts_once(db, q, start_date, end_date, client=client)
        except HTTPException as e:
            logger.warning(f"KOPIS 검색 실패, 이 검색어는 건너뜀: {q!r}")
            last_error = e
            continue
        any_succeeded = True
        # 결과가 API 상한(rows=50)에 도달하면 실제로는 더 많은 무관한 결과가 잘려나간 것 -> 검색어가
        # 너무 광범위하다는 뜻이라 못 믿고 버림 (예: "ONE"이 "TONE"/"Resone" 등에 부분일치해서 50건 걸림)
        if len(concerts) >= 50:
            logger.info(f"KOPIS 검색어가 너무 광범위함(결과 {len(concerts)}건, 상한 도달): {q!r} - 건너뜀")
            continue
        if concerts:
            if q != keyword:
                logger.info(f"KOPIS 검색어 축소: {keyword!r} → {q!r} ({len(concerts)}건)")
            if target_date is not None:
                concerts = _sort_by_date_match(concerts, target_date, venue)
            return q, concerts
    if last_error is not None and not any_succeeded:
        raise last_error
    return None, []


async def search_concerts(
    db: AsyncSession,
    keyword: str,
    start_date: date | None = None,
    end_date: date | None = None,
    venue: str | None = None,
    client: httpx.AsyncClient | None = None,
) -> list[Concert]:
    _, concerts = await _search_concerts_matched(db, keyword, start_date, end_date, venue, client=client)
    return concerts


_PAREN_RE = re.compile(r"[\(（][^\)）]*[\)）]")


# "Yuuri(유우리) Live in Seoul"처럼 영문명 바로 뒤에 괄호로 한글 병기가 붙어있으면, 끝단어부터
# 잘라내는 축소 검색으로는 이 괄호를 절대 못 떼어낼 수 있음 (예: 축소해도 "Yuuri(유우리) Live in
# Seoul"까지만 남고 실제 등록명 "Yuuri Live in Seoul"과는 괄호 때문에 영영 안 겹침). 괄호 안 내용을
# 통째로 제거한 버전을 추가 후보로 넣어주면 이런 케이스를 추가 API 호출 없이 커버할 수 있음
def _strip_parenthetical(s: str) -> str:
    stripped = _PAREN_RE.sub("", s)
    return re.sub(r"\s+", " ", stripped).strip()


_QUOTE_RE = re.compile(r"[\"“”‘’「」『』]")


# OCR 후보 줄이 많을 때 KOPIS 호출이 무한정 늘어나지 않도록 제목 후보 자체를 상한선까지만 시도
# (보통 앞쪽 후보일수록 실제 제목일 확률이 높으므로 순서상 앞쪽만 남겨도 실효성 손실이 적음)
_MAX_TITLE_KEYWORDS = 6


# 티켓 안내문 문장 끝("~없습니다", "~바랍니다", "~하세요")과 좌석 줄("R석 1층 5열 12번", "입장번호 150번")
_NOTICE_SENTENCE_RE = re.compile(r"(니다|세요|십시오)[.!]?$")
_NOTICE_SENTENCE_MIN_LEN = 25  # 이보다 긴 안내문 문장은 결과를 찾기 전에도 건너뜀
_SEAT_LINE_RE = re.compile(r"\d+\s*열|\d+\s*번$|입장\s*번호|정리\s*번호|\d+\s*층|구역")
# 공연명일 리 없는 줄 - 글머리표로 시작하는 안내 줄, 유의사항 제목, "본 티켓은", 좌석 종류만 있는 줄("스탠딩 s").
# OCR이 문장을 중간에 끊어 "~니다"로 안 끝나도 걸리게 함. "스탠딩에그"처럼 붙은 이름은 안 걸림
_NON_TITLE_LINE_RE = re.compile(
    r"^[•·※▶►■□○●◆◇]|유의\s*사항|안내\s*및|본\s*티켓|^(스탠딩|지정석|비지정석)(\s|$)"
)


# 검색어 구체성 점수 - 한글 같은 전각 문자는 정보량이 많아 2, 나머지는 1로 셈
def _query_specificity(q: str) -> int:
    return sum(2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1 for ch in q)


# 제목 후보를 전부 시도해, 날짜로 교차검증된 결과 중 실제로 결과가 나온 검색어가 가장 구체적인 후보의 결과를 반환
# ("FESTIVAL" 같은 흔한 단어가 기간 긴 무관한 공연에 걸리는 걸 막음). 동률이면 앞 후보, 다른 후보 결과는 안 섞음.
# 날짜가 없으면 교차검증 불가라 실패 처리(실샘플 98%는 날짜 추출됨). 중복 키워드는 한 번만, HTTP client는 공유
async def search_concerts_multi(
    db: AsyncSession,
    keywords: list[str],
    start_date: date | None = None,
    end_date: date | None = None,
    venue: str | None = None,
) -> list[Concert]:
    tried: set[str] = set()
    target_date = _midpoint(start_date, end_date)
    expanded_keywords: list[str] = []
    for kw in keywords[:_MAX_TITLE_KEYWORDS]:
        # 티켓의 '"Grateful Yesterdays Tour 2026"'처럼 따옴표가 붙으면 KOPIS 부분일치 검색이 안 걸림
        kw = re.sub(r"\s+", " ", _QUOTE_RE.sub(" ", kw)).strip()
        expanded_keywords.append(kw)
        stripped = _strip_parenthetical(kw)
        if stripped and stripped != kw.strip():
            expanded_keywords.append(stripped)

    confident: list[tuple[str, list[Concert]]] = []  # (실제로 결과가 나온 검색어, 결과)
    # 지금까지 확신 결과 중 가장 구체적인 검색어 점수 - 동률이면 앞 후보가 이기므로, 이 점수를 못 넘는
    # 후보·축소 검색어는 결과가 나와도 선택될 수 없어 KOPIS 호출(요청당 0.35초 간격)을 건너뜀
    best_specificity = 0
    venue_key = (venue or "").strip()
    last_error: HTTPException | None = None
    any_succeeded = False
    async with httpx.AsyncClient(timeout=10.0) as client:
        for kw in expanded_keywords:
            kw = kw.strip()
            if not kw or kw in tried:
                continue
            tried.add(kw)
            # 이미 찾은 결과가 있으면 장소·좌석 줄과 안내문 문장("본 티켓은 ... 없습니다")은 더 안 찾아봄 - 찾기
            # 전엔 "...안녕하세요"처럼 문장으로 끝나는 진짜 공연명일 수도 있어 그대로 검색
            if confident and (
                kw == venue_key or _NOTICE_SENTENCE_RE.search(kw) or _SEAT_LINE_RE.search(kw)
            ):
                continue
            # 긴 안내문 문장은 공연명일 리 없는데 끝단어 축소로 열 번 넘게 검색돼 10초 넘게 걸린 적 있음 - 항상 건너뜀
            if len(kw) > _NOTICE_SENTENCE_MIN_LEN and _NOTICE_SENTENCE_RE.search(kw):
                continue
            # 제목을 못 찾았을 때 안내 줄을 끝단어 축소로 하나씩 검색해 KOPIS 13번(4.5초) 더 쓴 적 있음 - 항상 건너뜀
            if _NON_TITLE_LINE_RE.search(kw):
                continue
            if _query_specificity(kw) <= best_specificity:
                continue
            try:
                matched_q, concerts = await _search_concerts_matched(
                    db, kw, start_date, end_date, venue, client=client, min_specificity=best_specificity
                )
            except HTTPException as e:
                # 이 후보는 KOPIS 검색이 전부 실패(예: 방화벽 차단) -> 다음 후보로 계속 진행
                last_error = e
                continue
            any_succeeded = True
            if not concerts:
                continue
            # 날짜가 없으면 이 후보가 맞는지 검증할 방법이 없으므로 다음 후보로 넘어감
            # (모든 후보가 같은 target_date=None을 공유하므로, 결국 아래 최종 실패 처리로 귀결됨)
            if target_date is None:
                continue
            # concerts는 이미 날짜/장소 매칭 순으로 정렬돼 있으므로 1순위만 확인하면 됨.
            # 날짜가 안 맞는 매칭(예: "스탠딩"이 "스탠딩에그"에 우연히 걸린 경우)은 신뢰할 수 없으므로 버림
            if _is_confident_match(concerts[0], target_date):
                confident.append((matched_q, concerts))
                best_specificity = max(best_specificity, _query_specificity(matched_q))

        if confident:
            # max()는 동률이면 먼저 나온 것 반환
            return max(confident, key=lambda qc: _query_specificity(qc[0]))[1]

        # 제목 후보를 전부 시도해도 확신 가능한 결과가 없으면 마지막 수단으로 장소+날짜 검색
        # (장소+날짜 조합은 보통 1~2건으로 좁혀지는 강한 필터라 제목 표기가 완전히 어긋나도 찾아낼 수 있음)
        if venue and (start_date or end_date):
            try:
                venue_concerts = await search_concerts_by_venue(db, venue, start_date, end_date, client=client)
            except HTTPException:
                venue_concerts = []
            if venue_concerts:
                logger.info(f"KOPIS 제목 후보 전부 실패 → 장소+날짜 검색으로 대체 ({venue!r})")
                return venue_concerts

    # 후보 검색이 전부 KOPIS 오류였으면 "공연 없음"이 아니라 오류로 던짐(호출부가 이유를 구분)
    if last_error is not None and not any_succeeded:
        raise last_error
    # 확신 가능한 매칭이 끝까지 없으면 틀린 결과를 성공으로 오인하지 않도록 빈 목록 반환
    return []


# 아티스트명(소문자) -> [(user_id, 원본 아티스트명), ...] 역인덱스 구축
# 배치 1회 실행당 한 번만 호출해서 공연마다 팔로우 테이블을 재조회하지 않도록 함
async def _build_follow_index(db: AsyncSession) -> dict[str, list[tuple]]:
    result = await db.execute(
        select(ArtistFollow).where(
            func.jsonb_array_length(ArtistFollow.artists) > 0
        )
    )
    follows = result.scalars().all()

    index: dict[str, list[tuple]] = {}
    for follow in follows:
        for entry in follow.artists or []:
            name = entry.get("artist_name")
            if not name:
                continue
            index.setdefault(name.lower(), []).append((follow.user_id, name))

    # 밴드<->현재 멤버 관계로 인덱스 확장 - "잔나비" 팔로워가 KOPIS 멤버명만 있는 콘서트도
    # 받고, 멤버명을 팔로우한 유저가 밴드명만 있는 콘서트도 받게 함(app/services/artist_normalization.py)
    await expand_follow_index_with_group_relations(db, index)
    return index


# concert.artist_name 기반으로 팔로우 유저들에게 뉴스피드 생성 (중복 제외)
# follow_index를 넘기면 재조회 없이 재사용, 없으면 단발 호출로 간주해 직접 구축
# 매칭된 (user_id, artist_name) 목록을 반환함 - 호출부에서 NEW_CONCERT 알림 생성 시
# 아티스트 매칭을 다시 계산하지 않고 재사용하기 위함(신규 공연 배치 루프에서만 사용)
async def create_news_feeds_for_concert(
    db: AsyncSession, concert: Concert, follow_index: dict[str, list[tuple]] | None = None
) -> list[tuple]:
    if not concert.artist_name:
        return []

    if follow_index is None:
        follow_index = await _build_follow_index(db)

    # 매칭되는 팔로워 및 아티스트명 수집. 같은 유저가 그룹+현재 멤버 여러 명으로 동시에
    # 매칭될 수 있어서(페스티벌 라인업에 한 그룹의 멤버가 여러 명 등장하는 경우 등) 유저당
    # 1건만 남도록 dedup - schedule_new_concert_notifications의 동일 패턴 참고
    matched_by_user: dict = {}
    for artist in concert.artist_name:
        for user_id, artist_name in follow_index.get(artist.lower(), []):
            matched_by_user.setdefault(user_id, artist_name)

    if not matched_by_user:
        return []

    matched = list(matched_by_user.items())

    # 이미 존재하는 뉴스피드 일괄 조회 (N+1 방지)
    matched_user_ids = list(matched_by_user.keys())
    existing_result = await db.execute(
        select(NewsFeed.user_id).where(
            NewsFeed.concert_id == concert.id,
            NewsFeed.user_id.in_(matched_user_ids),
        )
    )
    existing_user_ids = set(existing_result.scalars().all())

    rows = [
        {"user_id": user_id, "concert_id": concert.id, "artist_name": artist_name}
        for user_id, artist_name in matched
        if user_id not in existing_user_ids
    ]
    if rows:
        # 팔로우 즉시 생성과 겹쳐 이미 있으면 건너뜀 - 유니크 위반으로 야간 배치 전체가 롤백되지 않도록 함
        await db.execute(
            pg_insert(NewsFeed).values(rows).on_conflict_do_nothing(constraint="uq_news_feeds_user_concert")
        )

    return matched


# 배치 1회당 최대 조회 페이지 수 (무한 루프 방지용 안전장치, rows=100 기준 최대 20000건)
_MAX_KOPIS_LIST_PAGES = 200

# 공연장 규모로 대상을 좁히고 싶을 때 키워드를 채워 넣으면 됨 (비어있으면 필터 비활성화)
# 속도 제한(throttle_kopis_request) + 1회당 처리 상한(_MAX_NEW_CONCERTS_PER_RUN)으로
# API 이용제한 문제는 이미 방어되므로 현재는 필터링하지 않음
_LARGE_VENUE_KEYWORDS: list[str] = []

# 요청 파라미터 genrenm은 KOPIS 쪽에서 실제로 필터링해주지 않는 것으로 확인됨(연극/뮤지컬 등이 섞여 들어옴)
# 그래서 응답의 genrenm 필드값을 클라이언트에서 직접 걸러냄 (비어있으면 필터 비활성화)
_ALLOWED_GENRES: list[str] = ["대중음악"]


# fcltynm(공연장명)에 대형 공연장 키워드가 포함되는지 확인 (키워드 목록이 비면 전체 통과)
def _is_large_venue(fclty_name: str) -> bool:
    if not _LARGE_VENUE_KEYWORDS:
        return True
    return any(keyword in fclty_name for keyword in _LARGE_VENUE_KEYWORDS)


# genrenm(장르명)이 허용 목록에 포함되는지 확인 (목록이 비면 전체 통과)
def _is_allowed_genre(genre_name: str) -> bool:
    if not _ALLOWED_GENRES:
        return True
    return genre_name in _ALLOWED_GENRES


# KOPIS 목록 API 전체 페이지 순회하여 대형 공연장 kopis_id만 수집
async def _fetch_all_kopis_ids(client: httpx.AsyncClient, today: date, end_date: date) -> list[str]:
    kopis_ids: list[str] = []
    cpage = 1

    while cpage <= _MAX_KOPIS_LIST_PAGES:
        params = {
            "service": settings.KOPIS_API_KEY,
            "stdate": today.strftime("%Y%m%d"),
            "eddate": end_date.strftime("%Y%m%d"),
            "genrenm": "대중음악",
            "rows": 100,
            "cpage": cpage,
        }
        try:
            response = await _kopis_get(client, "pblprfr", params)
        except httpx.HTTPError as e:
            logger.warning(f"KOPIS 배치 목록 조회 실패 (cpage={cpage}): {e}")
            break

        if response.status_code != 200:
            logger.warning(f"KOPIS 배치 목록 조회 실패 (cpage={cpage})")
            break

        # 응답이 200이어도 몸체가 깨져있으면(순간 오류 등) 그 페이지만 포기하고 지금까지
        # 모은 kopis_id는 반환 -> 한 페이지 파싱 실패로 그날 배치 전체가 죽는 것을 방지
        try:
            root = ET.fromstring(response.content)
        except ET.ParseError as e:
            logger.warning(f"KOPIS 배치 목록 응답 파싱 실패 (cpage={cpage}): {e}")
            break

        entries = root.findall("db")
        page_ids = [
            elem.findtext("mt20id", "").strip()
            for elem in entries
            if elem.findtext("mt20id", "").strip()
            and _is_large_venue(elem.findtext("fcltynm", "") or "")
            and _is_allowed_genre(elem.findtext("genrenm", "") or "")
        ]
        kopis_ids.extend(page_ids)

        # 마지막 페이지 판단은 필터링 전 원본 응답 건수 기준 (필터링 후 건수로 판단하면 조기 종료될 수 있음)
        if len(entries) < 100:
            break
        cpage += 1

    return kopis_ids


# 신규 공연 상세 조회 동시 요청 수 제한 (KOPIS API 레이트리밋 고려)
_KOPIS_DETAIL_CONCURRENCY = 4


# 배치로 대량 상세 조회 시 KOPIS 쪽에서 순간적으로 거부(400)하는 경우가 있어 재시도로 흡수
_KOPIS_DETAIL_MAX_RETRIES = 3
_KOPIS_DETAIL_RETRY_BACKOFF = 1.0


# 세마포어로 동시성 제한하며 상세 조회 (DB 접근 없이 fetch+파싱만 수행, 실패 시 None)
async def _fetch_new_concert_data(
    client: httpx.AsyncClient, kopis_id: str, semaphore: asyncio.Semaphore
) -> dict | None:
    async with semaphore:
        last_error: Exception | None = None
        for attempt in range(_KOPIS_DETAIL_MAX_RETRIES):
            try:
                return await fetch_kopis_detail_data(client, kopis_id)
            except KopisNoData:
                logger.warning(f"KOPIS 상세 없음 ({kopis_id})")
                return None
            except Exception as e:
                last_error = e
                if attempt < _KOPIS_DETAIL_MAX_RETRIES - 1:
                    await asyncio.sleep(_KOPIS_DETAIL_RETRY_BACKOFF * (attempt + 1))
        logger.warning(f"KOPIS 상세 조회 실패 ({kopis_id}): {last_error}")
        return None


# 1회 실행당 상세조회할 신규 공연 최대 건수 (초기 대량 백필을 여러 날에 나눠 처리하기 위한 상한)
_MAX_NEW_CONCERTS_PER_RUN = 3000


# KOPIS 일별 배치: 신규 공연 수집 + 뉴스피드 생성
async def sync_daily_concerts(db: AsyncSession) -> None:
    today = date.today()
    end_date = today + timedelta(days=365)

    async with httpx.AsyncClient(timeout=10.0) as client:
        kopis_ids = await _fetch_all_kopis_ids(client, today, end_date)

    if not kopis_ids:
        return

    # DB에 이미 있는 공연 조회
    result = await db.execute(
        select(Concert).where(Concert.kopis_id.in_(kopis_ids))
    )
    existing = {c.kopis_id: c for c in result.scalars().all()}

    # 팔로우 역인덱스를 배치 1회당 한 번만 구축해 공연마다 재조회하지 않도록 함
    follow_index = await _build_follow_index(db)

    new_kopis_ids = [kid for kid in kopis_ids if kid not in existing]
    logger.info(
        f"KOPIS 조회 대상 총 {len(kopis_ids)}건 (기존 {len(existing)}건, 신규 {len(new_kopis_ids)}건)"
    )

    # 1회 실행당 처리량 상한 (초기 대량 백필을 여러 날에 걸쳐 나눠 처리하기 위함)
    # 상한에 걸려 못 받은 나머지는 계속 "신규" 상태로 남아 다음 실행(다음날 자정 배치 등)에서 이어서 처리됨
    if len(new_kopis_ids) > _MAX_NEW_CONCERTS_PER_RUN:
        logger.info(
            f"신규 공연 {len(new_kopis_ids)}건 중 {_MAX_NEW_CONCERTS_PER_RUN}건만 이번 실행에서 처리, 나머지는 다음 실행에서 처리"
        )
        new_kopis_ids = new_kopis_ids[:_MAX_NEW_CONCERTS_PER_RUN]

    # 신규 공연 상세 조회는 동시성 제한을 걸어 병렬로 수행 (DB 세션은 공유하지 않음)
    if new_kopis_ids:
        semaphore = asyncio.Semaphore(_KOPIS_DETAIL_CONCURRENCY)
        async with httpx.AsyncClient(timeout=10.0) as client:
            results = await asyncio.gather(
                *(_fetch_new_concert_data(client, kid, semaphore) for kid in new_kopis_ids)
            )

        # 아티스트명 정규화용 기존 아티스트 집합도 배치 1회당 한 번만 구축해 재사용
        # (건마다 재조회하면 신규 공연이 많은 초기 백필에서 DB 왕복이 크게 늘어남)
        known_artist_names = await get_known_artist_names(db)

        # DB upsert + 뉴스피드 생성은 세션이 공유되므로 순차 처리
        for data in results:
            if data is None:
                continue
            concert = await _upsert_concert(db, data, known_artist_names)
            matched = await create_news_feeds_for_concert(db, concert, follow_index)
            # NEW_CONCERT 알림은 여기(진짜 신규 공연)에서만 생성 - 아래 기존 공연
            # 백필 루프나 온디맨드 상세조회에서는 생성하지 않음(schedule_new_concert_notifications 문서 참고)
            await schedule_new_concert_notifications(db, concert, matched)
            await db.commit()

    # 이미 있고 아티스트 정보 있음: API 재호출 없이 뉴스피드만 생성. 대부분 매칭 없이 끝나는 수천 건이라
    # 건마다 커밋하지 않고 마지막에 한 번만 (실패해도 다음 배치가 이미 있는 피드는 건너뛰고 다시 만듦)
    for kopis_id in kopis_ids:
        concert = existing.get(kopis_id)
        if concert is not None and concert.artist_name:
            await create_news_feeds_for_concert(db, concert, follow_index)
    await db.commit()


# KOPIS의 Y/N 플래그를 bool로 - 필드가 없거나 다른 값이면 None(미확인)
def _parse_yes_no(value: str | None) -> bool | None:
    value = (value or "").strip().upper()
    if value == "Y":
        return True
    if value == "N":
        return False
    return None


# KOPIS 러닝타임 문자열("1시간 30분", "2시간", "90분")을 분으로 변환. 괄호 안 부가 설명
# ("(인터미션 20분 포함)")은 합산에서 제외하고, 못 읽거나 0이면 None
def _parse_runtime_minutes(value: str | None) -> int | None:
    text = re.sub(r"\([^)]*\)", "", value or "")
    hours = re.search(r"(\d+)\s*시간", text)
    minutes = re.search(r"(\d+)\s*분", text)
    total = (int(hours.group(1)) * 60 if hours else 0) + (int(minutes.group(1)) if minutes else 0)
    return total or None


# KOPIS가 상세 정보를 더 이상 안 줌(returncode 04 NODATA) - 장르 불일치 404와 구분하기 위한 예외
class KopisNoData(HTTPException):
    def __init__(self) -> None:
        super().__init__(status_code=404, detail="KOPIS에 공연 상세 정보가 없습니다.")


# KOPIS 상세 API 호출 + XML 파싱만 수행 (DB 접근 없음 -> 병렬 호출 가능)
async def fetch_kopis_detail_data(client: httpx.AsyncClient, kopis_id: str) -> dict:
    response = await _kopis_get(client, f"pblprfr/{kopis_id}", {"service": settings.KOPIS_API_KEY})

    if response.status_code != 200:
        raise HTTPException(status_code=502, detail="KOPIS API 호출에 실패했습니다.")

    root = ET.fromstring(response.content)
    elem = root.find("db")
    if elem is None:
        raise HTTPException(status_code=404, detail="공연 정보를 찾을 수 없습니다.")

    # 삭제/재발급된 ID는 db 요소는 오지만 mt20id 없이 NODATA ERROR만 옴
    if not elem.findtext("mt20id") and (elem.findtext("returncode") or "").strip() == "04":
        raise KopisNoData()

    # 목록/검색 계열 API는 장르를 클라이언트 사이드에서 걸러내지만(_fetch_all_kopis_ids,
    # _fetch_and_upsert_concerts), 이 상세 조회는 kopis_id 하나만 알면 어디서든(스캔 후보 검색,
    # 공연장 검색 등을 거치지 않고도) 호출될 수 있어 그 필터를 안 거칠 수 있다. 그래서 여기서도
    # 한 번 더 확인 - 그래야 대중음악이 아닌 공연(클래식/발레/연극 등)이 이 경로로 새어 들어오지 않음
    if not _is_allowed_genre(elem.findtext("genrenm") or ""):
        raise HTTPException(status_code=404, detail="대중음악 공연만 등록할 수 있습니다.")

    # 공연 상세 정보 파싱
    start_raw = (elem.findtext("prfpdfrom") or "").strip()
    end_raw = (elem.findtext("prfpdto") or "").strip()
    prfcast = (elem.findtext("prfcast") or "").strip()
    pcseguidance = (elem.findtext("pcseguidance") or "").strip()
    dtguidance = (elem.findtext("dtguidance") or "").strip()

    # relates 파싱: 예매 사이트 링크 추출
    ticketing_links: dict[str, str] = {}
    relates_elem = elem.find("relates")
    if relates_elem is not None:
        for relate in relates_elem.findall("relate"):
            site_name = (relate.findtext("relatenm") or "").strip()
            site_url = (relate.findtext("relateurl") or "").strip()
            if site_name and site_url:
                key = find_site_key(site_name)
                if key:
                    ticketing_links[key] = site_url

    name = elem.findtext("prfnm") or ""
    return {
        "kopis_id": kopis_id,
        "name": name,
        "artist_name": _parse_artists(prfcast) if prfcast else [],
        "venue": elem.findtext("fcltynm") or None,
        "start_date": _parse_date(start_raw),
        "start_time": _parse_start_time(dtguidance) if dtguidance else None,
        "end_date": _parse_date(end_raw),
        "genre": [g for g in [elem.findtext("genrenm")] if g],
        "poster_url": _normalize_poster_url(elem.findtext("poster")),
        "description": elem.findtext("sty") or None,
        "price": _parse_price(pcseguidance),
        "event_type": _classify_event_type(name),
        "ticketing_links": ticketing_links or None,
        "visit": _parse_yes_no(elem.findtext("visit")),
        "runtime_minutes": _parse_runtime_minutes(elem.findtext("prfruntime")),
        "kopis_detail_synced_at": datetime.now(timezone.utc),
    }


# KOPIS 공연 상세 조회 (kopis_id -> Concert + DB upsert)
async def get_concert_detail(
    db: AsyncSession, kopis_id: str, follow_index: dict[str, list[tuple]] | None = None
) -> Concert:
    async with httpx.AsyncClient(timeout=10.0) as client:
        try:
            data = await fetch_kopis_detail_data(client, kopis_id)
        except KopisNoData:
            await db.execute(
                update(Concert).where(Concert.kopis_id == kopis_id).values(kopis_missing_at=datetime.now(timezone.utc))
            )
            await db.commit()
            raise

    concert = await _upsert_concert(db, data)
    concert.kopis_missing_at = None
    await create_news_feeds_for_concert(db, concert, follow_index)
    await db.commit()
    await db.refresh(concert)
    return concert


# 다중 아티스트로 확정된(FESTIVAL) 공연의 ticketing_links를 KOPIS에서 다시 받아와 갱신 -
# kopis_detail_synced_at이 채워지면 GET 재호출 안 해서 유저 최초 조회 시점에 고정되는 문제.
# 라인업 재확인 배치에서 같이 호출돼 ticketing_links만 덮어씀(artist_name은 안 건드림).
# KOPIS가 새 값을 안 주면 기존 링크 유지(크롤링 대상을 잃는 회귀 방지)
async def refresh_ticketing_links(concert: Concert) -> bool:
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            data = await fetch_kopis_detail_data(client, concert.kopis_id)
    except KopisNoData:
        concert.kopis_missing_at = datetime.now(timezone.utc)
        return False
    except HTTPException as e:
        logger.warning(f"페스티벌 예매링크 재동기화 실패 ({concert.kopis_id}): {e.detail}")
        return False

    new_links = data.get("ticketing_links")
    if not new_links or new_links == concert.ticketing_links:
        return False

    concert.ticketing_links = new_links
    concert.kopis_detail_synced_at = datetime.now(timezone.utc)
    return True


# 자정 배치: 진행예정 FESTIVAL 공연의 예매링크만 갱신. 원래 라인업 재확인 크롤링에 포함돼 있었는데
# 크롤링을 끄면서 분리함. 한 건이 실패해도 나머지는 진행하도록 건별로 세션을 열고 커밋
async def refresh_festival_ticketing_links() -> int:
    async with AsyncSessionLocal() as db:
        result = await db.execute(
            select(Concert.id).where(
                Concert.event_type == EventType.FESTIVAL.value,
                Concert.end_date > datetime.now(timezone.utc),
            )
        )
        concert_ids = result.scalars().all()

    updated = 0
    for concert_id in concert_ids:
        try:
            async with AsyncSessionLocal() as db:
                concert = await db.get(Concert, concert_id)
                if concert is None:
                    continue
                if await refresh_ticketing_links(concert):
                    updated += 1
                await db.commit()
        except Exception:
            logger.exception(f"페스티벌 예매링크 갱신 실패: {concert_id}")
    logger.info(f"페스티벌 예매링크 갱신 완료: 대상 {len(concert_ids)}건, 변경 {updated}건")
    return updated
