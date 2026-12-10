import uuid
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, patch

import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy import update

from app.main import app
from app.core.database import AsyncSessionLocal
from app.models.concert import Concert
from app.models.ticket import Ticket
from app.services.social import cleanup_ended_concert_follows
from conftest import _get_token, kopis_mock


# 헬퍼

# KOPIS 공연 상세 XML 생성 (아티스트 지정 가능)
def _make_detail_xml(kopis_id: str, artist: str) -> bytes:
    return (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f"<dbs><db>"
        f"<mt20id>{kopis_id}</mt20id>"
        f"<prfnm>{kopis_id} 공연</prfnm>"
        f"<prfpdfrom>2030.06.01</prfpdfrom>"
        f"<prfpdto>2030.06.30</prfpdto>"
        f"<fcltynm>테스트공연장</fcltynm>"
        f'<poster>https://example.com/poster.jpg</poster>'
        f"<genrenm>대중음악</genrenm>"
        f"<prfcast>{artist}</prfcast>"
        f"<pcseguidance>R석 110,000원</pcseguidance>"
        f"<sty>공연 소개</sty>"
        f"</db></dbs>"
    ).encode("utf-8")


# KOPIS mock으로 공연 상세 조회 후 concert_id 반환 (kopis_id를 직접 지정)
async def _fetch_concert(kopis_id: str, artist: str, token: str) -> str:
    xml = _make_detail_xml(kopis_id, artist)
    with kopis_mock(xml):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            res = await ac.get(
                f"/api/v1/concerts/{kopis_id}",
                headers={"Authorization": f"Bearer {token}"},
            )
    assert res.status_code == 200
    return res.json()["id"]


# 선호 아티스트 조회 테스트

# 초기 조회 시 빈 목록 반환 테스트
@pytest.mark.asyncio
async def test_get_artist_follow_empty():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/artists", headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert res.json()["artists"] == []


# 미인증 요청 401 테스트
@pytest.mark.asyncio
async def test_get_artist_follow_no_auth_401():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/artists")

    assert res.status_code == 401


# 선호 아티스트 수정 테스트

# 아티스트 목록 수정 성공 테스트
@pytest.mark.asyncio
async def test_update_artist_follow_success():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": "아이유"}, {"artist_name": "BTS", "kopis_artist_id": "KA001"}]},
            headers=headers,
        )

    assert res.status_code == 200
    data = res.json()
    assert len(data["artists"]) == 2
    names = [a["artist_name"] for a in data["artists"]]
    assert "아이유" in names
    assert "BTS" in names


# 수정 후 재조회 시 반영 확인 테스트
@pytest.mark.asyncio
async def test_update_artist_follow_persisted():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": "아이유"}]},
            headers=headers,
        )
        res = await ac.get("/api/v1/social/artists", headers=headers)

    assert res.status_code == 200
    assert res.json()["artists"][0]["artist_name"] == "아이유"


# 목록 전체 교체 확인 테스트
@pytest.mark.asyncio
async def test_update_artist_follow_replaces_all():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": "아이유"}, {"artist_name": "BTS"}]},
            headers=headers,
        )
        res = await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": "뉴진스"}]},
            headers=headers,
        )

    assert res.status_code == 200
    data = res.json()
    assert len(data["artists"]) == 1
    assert data["artists"][0]["artist_name"] == "뉴진스"


# 빈 목록으로 전체 초기화 테스트
@pytest.mark.asyncio
async def test_update_artist_follow_clear():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": "아이유"}]},
            headers=headers,
        )
        res = await ac.patch("/api/v1/social/artists", json={"artists": []}, headers=headers)

    assert res.status_code == 200
    assert res.json()["artists"] == []


# 찜 공연 조회 테스트

# 초기 조회 시 빈 목록 반환 테스트
@pytest.mark.asyncio
async def test_get_concert_follow_empty():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/concerts", headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert res.json()["concerts"] == []


# 미인증 요청 401 테스트
@pytest.mark.asyncio
async def test_get_concert_follow_no_auth_401():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/concerts")

    assert res.status_code == 401


# 찜 공연 수정 테스트

# 찜 공연 수정 성공 테스트
@pytest.mark.asyncio
async def test_update_concert_follow_success():
    token = await _get_token()
    kopis_id = f"PF_CFOLLOW_{uuid.uuid4().hex[:8]}"
    concert_id = await _fetch_concert(kopis_id, "테스트아티스트", token)
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )

    assert res.status_code == 200
    data = res.json()
    assert len(data["concerts"]) == 1
    assert data["concerts"][0]["concert_id"] == concert_id


# 찜할 때 걸던 크롤링을 LLM과 함께 꺼서 테스트도 같이 끔
# # 찜 등록 시 티켓팅 오픈일을 미리 알아낼 수 있도록 백그라운드로 크롤링이 트리거되는지 테스트
# # (아직 아무도 티켓을 등록 안 한 공연이라도 KOPIS 상세조회로 이미 채워진 ticketing_links로 시도됨)
# @pytest.mark.asyncio
# async def test_update_concert_follow_triggers_crawl():
#     token = await _get_token()
#     kopis_id = f"PF_CFOLLOW_CRAWL_{uuid.uuid4().hex[:8]}"
#     concert_id = await _fetch_concert(kopis_id, "테스트아티스트", token)
#     headers = {"Authorization": f"Bearer {token}"}
#
#     with patch("app.api.v1.endpoints.social.crawl_and_save", new=AsyncMock()) as mock_crawl:
#         async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
#             await ac.patch(
#                 "/api/v1/social/concerts",
#                 json={"concerts": [{"concert_id": concert_id}]},
#                 headers=headers,
#             )
#
#     mock_crawl.assert_awaited_once()
#     assert str(mock_crawl.call_args.args[0]) == concert_id


# 수정 후 재조회 시 반영 확인 테스트
@pytest.mark.asyncio
async def test_update_concert_follow_persisted():
    token = await _get_token()
    kopis_id = f"PF_CFOLLOW_{uuid.uuid4().hex[:8]}"
    concert_id = await _fetch_concert(kopis_id, "테스트아티스트", token)
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )
        res = await ac.get("/api/v1/social/concerts", headers=headers)

    assert res.status_code == 200
    assert res.json()["concerts"][0]["concert_id"] == concert_id


# 목록 전체 교체 확인 테스트
@pytest.mark.asyncio
async def test_update_concert_follow_replaces_all():
    token = await _get_token()
    concert_id_1 = await _fetch_concert(f"PF_CFREPL_{uuid.uuid4().hex[:8]}", "테스트아티스트", token)
    concert_id_2 = await _fetch_concert(f"PF_CFREPL_{uuid.uuid4().hex[:8]}", "테스트아티스트", token)
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id_1}, {"concert_id": concert_id_2}]},
            headers=headers,
        )
        res = await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id_1}]},
            headers=headers,
        )

    assert res.status_code == 200
    assert len(res.json()["concerts"]) == 1
    assert res.json()["concerts"][0]["concert_id"] == concert_id_1


# 이미 티켓 등록된 공연은 찜 목록에 저장되지 않는지 테스트
@pytest.mark.asyncio
async def test_update_concert_follow_excludes_ticketed_concert():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    concert_id_1 = await _fetch_concert(f"PF_CFTKT_{uuid.uuid4().hex[:8]}", "테스트아티스트", token)
    concert_id_2 = await _fetch_concert(f"PF_CFTKT_{uuid.uuid4().hex[:8]}", "테스트아티스트", token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.post(
            "/api/v1/tickets",
            json={"concert_id": concert_id_1},
            headers=headers,
        )
        res = await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id_1}, {"concert_id": concert_id_2}]},
            headers=headers,
        )

    assert res.status_code == 200
    saved_ids = [c["concert_id"] for c in res.json()["concerts"]]
    assert saved_ids == [concert_id_2]


# 찜 공연 자동 해제 (배치) 테스트

# 이미 종료된 공연은 cleanup_ended_concert_follows가 돌면 찜 목록에서 빠지는지 테스트
@pytest.mark.asyncio
async def test_cleanup_ended_concert_follows_removes_ended():
    token = await _get_token()
    concert_id = await _fetch_concert(f"PF_CFEND_{uuid.uuid4().hex[:8]}", "테스트아티스트", token)
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )

    # 공연이 이미 끝난 것처럼 end_date를 과거로 직접 조작
    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Concert)
            .where(Concert.id == uuid.UUID(concert_id))
            .values(end_date=datetime(2020, 1, 1, tzinfo=timezone.utc))
        )
        await db.commit()
        await cleanup_ended_concert_follows(db)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/concerts", headers=headers)

    assert res.json()["concerts"] == []


# 아직 안 끝난 공연은 cleanup_ended_concert_follows가 돌아도 그대로 남는지 테스트
@pytest.mark.asyncio
async def test_cleanup_ended_concert_follows_keeps_upcoming():
    token = await _get_token()
    concert_id = await _fetch_concert(f"PF_CFKEEP_{uuid.uuid4().hex[:8]}", "테스트아티스트", token)
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )

    async with AsyncSessionLocal() as db:
        await cleanup_ended_concert_follows(db)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/concerts", headers=headers)

    assert res.json()["concerts"][0]["concert_id"] == concert_id


# 뉴스피드 조회 테스트

# 초기 뉴스피드 빈 목록 테스트
@pytest.mark.asyncio
async def test_get_news_feed_empty():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert res.json() == []


# 팔로우 아티스트의 공연 상세 조회 시 뉴스피드 자동 생성 테스트
@pytest.mark.asyncio
async def test_news_feed_created_on_artist_concert_detail():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"뉴스피드아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    await _fetch_concert(kopis_id, artist_name, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert res.status_code == 200
    feed = res.json()
    assert len(feed) == 1
    assert feed[0]["artist_name"] == artist_name
    assert feed[0]["is_read"] is False
    assert feed[0]["concert"] is not None
    # 페스티벌 "외 N팀" 표시용 공연 전체 출연진
    assert artist_name in feed[0]["concert"]["artist_name"]


# NewsFeedConcert에 ticketing_date/ticketing_phases가 빠져있어 아티스트 소식 카드가 항상
# "미정"으로 뜨던 문제 수정 테스트
@pytest.mark.asyncio
async def test_news_feed_includes_ticketing_date_and_phases():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"뉴스피드티케팅아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEEDTKT_{uuid.uuid4().hex[:8]}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    concert_id = await _fetch_concert(kopis_id, artist_name, token)
    ticketing_date = datetime(2030, 5, 1, tzinfo=timezone.utc)
    phases = [{"phase": "선예매", "date": "2030-05-01"}, {"phase": "일반예매", "date": "2030-05-08"}]
    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Concert)
            .where(Concert.id == concert_id)
            .values(ticketing_date=ticketing_date, ticketing_phases=phases)
        )
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert res.status_code == 200
    concert = res.json()[0]["concert"]
    assert concert["ticketing_date"] is not None
    assert concert["ticketing_phases"] == phases


# limit/offset 파라미터로 페이지네이션되는지, 생략 시 기본값(최대 200건)이 적용되는지 테스트
@pytest.mark.asyncio
async def test_news_feed_pagination():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"피드페이지아티스트_{uuid.uuid4().hex}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    for i in range(5):
        await _fetch_concert(f"PF_FEEDPAGE_{i}_{uuid.uuid4().hex[:8]}", artist_name, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        default_res = await ac.get("/api/v1/social/feed", headers=headers)
        limited_res = await ac.get("/api/v1/social/feed", params={"limit": 2}, headers=headers)
        offset_res = await ac.get("/api/v1/social/feed", params={"limit": 2, "offset": 2}, headers=headers)

    assert len(default_res.json()) == 5
    assert len(limited_res.json()) == 2
    assert len(offset_res.json()) == 2
    first_page_ids = {f["id"] for f in limited_res.json()}
    second_page_ids = {f["id"] for f in offset_res.json()}
    assert first_page_ids.isdisjoint(second_page_ids)


# 미팔로우 아티스트 공연 상세 조회 시 뉴스피드 미생성 테스트
@pytest.mark.asyncio
async def test_news_feed_not_created_for_non_followed_artist():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": "팔로우아티스트"}]},
            headers=headers,
        )

    await _fetch_concert(f"PF_FEED_{uuid.uuid4().hex[:8]}", "미팔로우아티스트X", token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert res.status_code == 200
    assert res.json() == []


# 동일 공연 중복 뉴스피드 미생성 테스트
@pytest.mark.asyncio
async def test_news_feed_no_duplicate():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"뉴스피드아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"
    xml = _make_detail_xml(kopis_id, artist_name)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    # 동일 공연 두 번 조회 (두 번째는 DB 캐시 반환 -> 뉴스피드 미생성)
    with kopis_mock(xml):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            await ac.get(f"/api/v1/concerts/{kopis_id}", headers=headers)
            await ac.get(f"/api/v1/concerts/{kopis_id}", headers=headers)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert res.status_code == 200
    assert len(res.json()) == 1


# 이미 존재하는 공연의 아티스트를 나중에 팔로우하면 즉시 뉴스피드 생성 테스트
@pytest.mark.asyncio
async def test_news_feed_created_immediately_on_follow_for_existing_concert():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"뒤늦은팔로우아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    # 공연을 먼저 생성 (아직 팔로우 안 한 상태)
    await _fetch_concert(kopis_id, artist_name, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)
    assert res.json() == []

    # 이후에 해당 아티스트를 팔로우 -> 배치를 기다리지 않고 바로 반영돼야 함
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert res.status_code == 200
    feed = res.json()
    assert len(feed) == 1
    assert feed[0]["artist_name"] == artist_name


# 팔로우 즉시 피드 생성은 공연 쪽 표기와 대소문자가 달라도 매칭되고, 피드엔 공연 쪽 표기가 남는지 테스트
# (SQL에서 공연을 좁히는 필터도 파이썬 비교와 같이 대소문자를 무시해야 함)
@pytest.mark.asyncio
async def test_news_feed_on_follow_matches_case_insensitively():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    concert_artist = f"CaseBand_{uuid.uuid4().hex.upper()}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"
    await _fetch_concert(kopis_id, concert_artist, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": concert_artist.lower()}]},
            headers=headers,
        )
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert [f["artist_name"] for f in res.json()] == [concert_artist]


# D-day(공연 당일)/지나간 공연 소식은 조회 시점에 걸러지는지 테스트. 생성 시점엔
# 미래 공연이라 정상 생성됐다가, 시간이 지나 당일/과거가 된 경우를 재현(한 번
# 만들어진 NewsFeed는 안 지워지는 정책이라 생성 시점 필터만으론 못 잡는 케이스)
@pytest.mark.asyncio
async def test_news_feed_excludes_dday_and_past_concerts():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"디데이아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    concert_id = await _fetch_concert(kopis_id, artist_name, token)

    # 미래 공연(2030년)이라 소식이 정상 생성된 것을 먼저 확인
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)
    assert len(res.json()) == 1

    # start_date를 "오늘(KST) 당일" 값으로 조작 - KOPIS 관례상 그 날짜의 KST
    # 자정을 UTC로 표기하므로 동일하게 구성
    kst = timezone(timedelta(hours=9))
    now_kst = datetime.now(timezone.utc).astimezone(kst)
    today_as_stored = datetime(
        now_kst.year, now_kst.month, now_kst.day, tzinfo=timezone.utc
    )

    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Concert)
            .where(Concert.id == uuid.UUID(concert_id))
            .values(start_date=today_as_stored)
        )
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)
    assert res.json() == [], "D-day 공연은 소식에 안 보여야 함"

    # 지나간 공연으로 조작
    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Concert)
            .where(Concert.id == uuid.UUID(concert_id))
            .values(start_date=datetime(2020, 1, 1, tzinfo=timezone.utc))
        )
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)
    assert res.json() == [], "지나간 공연은 소식에 안 보여야 함"


# 티켓 등록한 공연은 소식에서 제외 (여러 날 공연은 하루만 등록해도 전체 제외) 테스트
@pytest.mark.asyncio
async def test_news_feed_excludes_ticketed_concert():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        me = await ac.get("/api/v1/auth/me", headers=headers)
    user_id = uuid.UUID(me.json()["id"])
    artist_name = f"티켓제외아티스트_{uuid.uuid4().hex}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    # 2030.06.01~06.30 여러 날 공연 두 개 중 하나만 티켓 등록
    ticketed_id = await _fetch_concert(f"PF_FEED_{uuid.uuid4().hex[:8]}", artist_name, token)
    other_id = await _fetch_concert(f"PF_FEED_{uuid.uuid4().hex[:8]}", artist_name, token)
    async with AsyncSessionLocal() as db:
        db.add(Ticket(
            user_id=user_id,
            concert_id=uuid.UUID(ticketed_id),
            attended_date=datetime(2030, 6, 15, tzinfo=timezone.utc),
        ))
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)
    concert_ids = {item["concert_id"] for item in res.json()}
    assert concert_ids == {other_id}, "티켓 등록한 공연은 소식에 안 보여야 함"


# 이미 팔로우 중인 아티스트를 재저장(중복 포함)해도 뉴스피드 중복 생성 안 됨 테스트
@pytest.mark.asyncio
async def test_news_feed_no_duplicate_on_refollow_same_artist():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"재팔로우아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    await _fetch_concert(kopis_id, artist_name, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )
        # 동일 아티스트로 다시 PATCH (전체 교체지만 내용은 그대로)
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed", headers=headers)

    assert res.status_code == 200
    assert len(res.json()) == 1


# 미인증 요청 401 테스트
@pytest.mark.asyncio
async def test_get_news_feed_no_auth_401():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/social/feed")

    assert res.status_code == 401


# 뉴스피드 읽음 처리 테스트

# 읽음 처리 성공 테스트
@pytest.mark.asyncio
async def test_mark_feed_read_success():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"뉴스피드아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    await _fetch_concert(kopis_id, artist_name, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        feed_res = await ac.get("/api/v1/social/feed", headers=headers)
        feed_id = feed_res.json()[0]["id"]

        res = await ac.patch(f"/api/v1/social/feed/{feed_id}/read", headers=headers)

    assert res.status_code == 200
    assert res.json()["is_read"] is True
    assert res.json()["id"] == feed_id


# 읽음 처리 후 재조회 시 is_read=True 유지 테스트
@pytest.mark.asyncio
async def test_mark_feed_read_persisted():
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    artist_name = f"뉴스피드아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers=headers,
        )

    await _fetch_concert(kopis_id, artist_name, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        feed_res = await ac.get("/api/v1/social/feed", headers=headers)
        feed_id = feed_res.json()[0]["id"]
        await ac.patch(f"/api/v1/social/feed/{feed_id}/read", headers=headers)

        res = await ac.get("/api/v1/social/feed", headers=headers)

    feed = next(f for f in res.json() if f["id"] == feed_id)
    assert feed["is_read"] is True


# 존재하지 않는 뉴스피드 읽음 처리 404 테스트
@pytest.mark.asyncio
async def test_mark_feed_read_not_found_404():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.patch(
            f"/api/v1/social/feed/{uuid.uuid4()}/read",
            headers={"Authorization": f"Bearer {token}"},
        )

    assert res.status_code == 404


# 다른 유저의 뉴스피드 읽음 처리 404 테스트
@pytest.mark.asyncio
async def test_mark_feed_read_other_user_404():
    token_a = await _get_token()
    token_b = await _get_token()
    artist_name = f"뉴스피드아티스트_{uuid.uuid4().hex}"
    kopis_id = f"PF_FEED_{uuid.uuid4().hex[:8]}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/artists",
            json={"artists": [{"artist_name": artist_name}]},
            headers={"Authorization": f"Bearer {token_a}"},
        )

    await _fetch_concert(kopis_id, artist_name, token_a)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        feed_res = await ac.get(
            "/api/v1/social/feed",
            headers={"Authorization": f"Bearer {token_a}"},
        )
        feed_id = feed_res.json()[0]["id"]

        res = await ac.patch(
            f"/api/v1/social/feed/{feed_id}/read",
            headers={"Authorization": f"Bearer {token_b}"},
        )

    assert res.status_code == 404


# 같은 유저·공연의 소식은 DB에서도 하나만 허용(배치와 팔로우 즉시 생성이 겹쳐도 중복 안 생김)
@pytest.mark.asyncio
async def test_news_feed_unique_per_user_concert():
    from sqlalchemy.exc import IntegrityError

    from app.models.social import NewsFeed

    token = await _get_token()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        user_id = uuid.UUID((await ac.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {token}"})).json()["id"])
    now = datetime.now(timezone.utc)
    async with AsyncSessionLocal() as db:
        concert = Concert(
            kopis_id=f"PF_FEED_UQ_{uuid.uuid4().hex[:8]}", name="중복 소식", artist_name=["A"],
            start_date=now + timedelta(days=30), end_date=now + timedelta(days=30),
        )
        db.add(concert)
        await db.commit()
        db.add(NewsFeed(user_id=user_id, concert_id=concert.id, artist_name="A"))
        await db.commit()
        db.add(NewsFeed(user_id=user_id, concert_id=concert.id, artist_name="A"))
        with pytest.raises(IntegrityError):
            await db.commit()


# 수정 요청 목록/이름 길이 상한
def test_follow_update_limits():
    from pydantic import ValidationError

    from app.schemas.social import ArtistFollowUpdate, ConcertFollowUpdate

    with pytest.raises(ValidationError):
        ArtistFollowUpdate(artists=[{"artist_name": "a"}] * 501)
    with pytest.raises(ValidationError):
        ArtistFollowUpdate(artists=[{"artist_name": "a" * 201}])
    with pytest.raises(ValidationError):
        ConcertFollowUpdate(concerts=[{"concert_id": str(uuid.uuid4())}] * 501)
    assert len(ArtistFollowUpdate(artists=[{"artist_name": "a"}] * 500).artists) == 500
