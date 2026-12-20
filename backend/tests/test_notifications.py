import uuid
import pytest
from datetime import datetime, timezone, timedelta
from unittest.mock import patch
from httpx import AsyncClient, ASGITransport
from sqlalchemy import select, update

from app.main import app
from app.core.database import AsyncSessionLocal
from app.models.notification import Notification
from app.models.user import User
from app.services.notification import (
    _FCM_FAILED,
    _FCM_INVALID_TOKEN,
    _FCM_SENT,
    process_pending_notifications,
)
from conftest import _get_token, kopis_mock, _get_notifications_from_db


# 헬퍼

# 미래 공연 KOPIS XML 생성 (티켓 등록 시 알림 자동 생성용)
def _make_future_xml(kopis_id: str) -> bytes:
    return (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f"<dbs><db>"
        f"<mt20id>{kopis_id}</mt20id>"
        f"<prfnm>{kopis_id} 공연</prfnm>"
        f"<prfpdfrom>2030.06.01</prfpdfrom>"
        f"<prfpdto>2030.06.30</prfpdto>"
        f"<fcltynm>테스트공연장</fcltynm>"
        f"<genrenm>대중음악</genrenm>"
        f"<prfcast>테스트아티스트</prfcast>"
        f"<pcseguidance></pcseguidance>"
        f"<sty></sty>"
        f"</db></dbs>"
    ).encode("utf-8")


# 과거 공연 KOPIS XML 생성 (알림 미생성 검증용)
def _make_past_xml(kopis_id: str) -> bytes:
    return (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f"<dbs><db>"
        f"<mt20id>{kopis_id}</mt20id>"
        f"<prfnm>{kopis_id} 공연</prfnm>"
        f"<prfpdfrom>2000.01.01</prfpdfrom>"
        f"<prfpdto>2000.01.01</prfpdto>"
        f"<fcltynm>테스트공연장</fcltynm>"
        f"<genrenm>대중음악</genrenm>"
        f"<prfcast>테스트아티스트</prfcast>"
        f"<pcseguidance></pcseguidance>"
        f"<sty></sty>"
        f"</db></dbs>"
    ).encode("utf-8")


# KOPIS mock으로 공연 생성 후 concert_id 반환
async def _create_concert(kopis_id: str, xml: bytes) -> str:
    token = await _get_token()
    with kopis_mock(xml):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            res = await ac.get(
                f"/api/v1/concerts/{kopis_id}",
                headers={"Authorization": f"Bearer {token}"},
            )
    assert res.status_code == 200
    return res.json()["id"]


# 티켓 등록 후 ticket_id 반환
async def _create_ticket(concert_id: str, token: str) -> str:
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.post(
            "/api/v1/tickets",
            json={"concert_id": concert_id},
            headers={"Authorization": f"Bearer {token}"},
        )
    assert res.status_code == 201
    return res.json()["id"]


# 토큰으로 유저 ID 조회
async def _get_user_id(token: str) -> str:
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {token}"})
    return res.json()["id"]


# 유저 fcm_token 직접 설정
async def _set_fcm_token(user_id: uuid.UUID, fcm_token: str) -> None:
    async with AsyncSessionLocal() as db:
        await db.execute(update(User).where(User.id == user_id).values(fcm_token=fcm_token))
        await db.commit()


# 유저의 알림 전체를 ago만큼 과거로 예약 시각 변경 (발송 대상으로 만듦)
async def _make_due(user_id: uuid.UUID, ago: timedelta) -> None:
    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Notification)
            .where(Notification.user_id == user_id)
            .values(scheduled_at=datetime.now(timezone.utc) - ago)
        )
        await db.commit()


# 유저의 알림 전체를 DB에서 조회 (미발송 포함)
async def _get_user_notifications(user_id: uuid.UUID) -> list[Notification]:
    async with AsyncSessionLocal() as db:
        result = await db.execute(select(Notification).where(Notification.user_id == user_id))
        notifications = list(result.scalars().all())
    assert notifications
    return notifications


# 해당 유저의 첫 번째 알림 ID 조회 (목록 최신순 기준)
# GET /notifications는 이제 is_sent=True만 주므로, PATCH(읽음)/DELETE 테스트용으로
# "아무 알림이나 id 하나"가 필요한 이 헬퍼는 API 대신 DB에서 직접 가져옴(아직
# 미발송이어도 상관없이 id만 필요한 용도)
async def _get_first_notification_id(token: str) -> str:
    notifications = await _get_notifications_from_db(token)
    assert len(notifications) > 0
    return notifications[0]["id"]


# 알림 목록 조회 테스트

# 알림이 없을 때 빈 배열 반환 테스트
@pytest.mark.asyncio
async def test_list_notifications_empty():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert res.json() == []


# 미래 공연 티켓 등록 시 알림 자동 생성 테스트 (day_before + concert_day)
# GET /notifications가 이제 is_sent=True만 주므로, 등록 직후엔(아직 미발송)
# 목록이 비어있는 게 맞음 - 그것부터 확인하고, 스케줄 자체는 DB로 직접 확인
@pytest.mark.asyncio
async def test_list_notifications_created_by_ticket():
    concert_id = await _create_concert("PF_NOTIF_LIST_001", _make_future_xml("PF_NOTIF_LIST_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert res.json() == []  # 아직 발송 전이라 받은 알림함엔 안 뜸

    notifications = await _get_notifications_from_db(token)
    assert len(notifications) >= 2
    types = {n["type"] for n in notifications}
    assert "day_before" in types
    assert "concert_day" in types


# 다른 유저의 알림이 조회되지 않는 격리 테스트
@pytest.mark.asyncio
async def test_list_notifications_user_isolation():
    concert_id = await _create_concert("PF_NOTIF_ISO_001", _make_future_xml("PF_NOTIF_ISO_001"))
    token_a = await _get_token()
    token_b = await _get_token()
    await _create_ticket(concert_id, token_a)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers={"Authorization": f"Bearer {token_b}"})

    assert res.status_code == 200
    assert res.json() == []


# 미인증 요청 401 테스트
@pytest.mark.asyncio
async def test_list_notifications_no_auth_401():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications")

    assert res.status_code == 401


# 알림 읽음 처리 테스트

# 읽음 처리 성공 (is_read=True) 테스트
@pytest.mark.asyncio
async def test_mark_notification_as_read_success():
    concert_id = await _create_concert("PF_NOTIF_READ_001", _make_future_xml("PF_NOTIF_READ_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    notification_id = await _get_first_notification_id(token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.patch(
            f"/api/v1/notifications/{notification_id}/read",
            headers={"Authorization": f"Bearer {token}"},
        )

    assert res.status_code == 200
    assert res.json()["is_read"] is True
    assert res.json()["id"] == notification_id


# 존재하지 않는 알림 읽음 처리 404 테스트
@pytest.mark.asyncio
async def test_mark_notification_as_read_not_found_404():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.patch(
            f"/api/v1/notifications/{uuid.uuid4()}/read",
            headers={"Authorization": f"Bearer {token}"},
        )

    assert res.status_code == 404


# 다른 유저의 알림 읽음 처리 404 테스트
@pytest.mark.asyncio
async def test_mark_notification_other_user_404():
    concert_id = await _create_concert("PF_NOTIF_READ_OTHER_001", _make_future_xml("PF_NOTIF_READ_OTHER_001"))
    token_a = await _get_token()
    token_b = await _get_token()
    await _create_ticket(concert_id, token_a)
    notification_id = await _get_first_notification_id(token_a)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.patch(
            f"/api/v1/notifications/{notification_id}/read",
            headers={"Authorization": f"Bearer {token_b}"},
        )

    assert res.status_code == 404


# 알림 삭제 테스트

# 삭제 성공 후 목록에서 사라지는 테스트
# 방금 등록해서 아직 미발송인 알림이라 GET /notifications(이제 is_sent=True만
# 줌)로는 삭제 여부를 확인할 수 없음 - DB에서 직접 없어졌는지 확인
@pytest.mark.asyncio
async def test_delete_notification_success():
    concert_id = await _create_concert("PF_NOTIF_DEL_001", _make_future_xml("PF_NOTIF_DEL_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    notification_id = await _get_first_notification_id(token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        del_res = await ac.delete(
            f"/api/v1/notifications/{notification_id}",
            headers={"Authorization": f"Bearer {token}"},
        )

    assert del_res.status_code == 204
    ids = [n["id"] for n in await _get_notifications_from_db(token)]
    assert notification_id not in ids


# 존재하지 않는 알림 삭제 404 테스트
@pytest.mark.asyncio
async def test_delete_notification_not_found_404():
    token = await _get_token()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.delete(
            f"/api/v1/notifications/{uuid.uuid4()}",
            headers={"Authorization": f"Bearer {token}"},
        )

    assert res.status_code == 404


# 다른 유저의 알림 삭제 404 테스트
@pytest.mark.asyncio
async def test_delete_notification_other_user_404():
    concert_id = await _create_concert("PF_NOTIF_DEL_OTHER_001", _make_future_xml("PF_NOTIF_DEL_OTHER_001"))
    token_a = await _get_token()
    token_b = await _get_token()
    await _create_ticket(concert_id, token_a)
    notification_id = await _get_first_notification_id(token_a)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.delete(
            f"/api/v1/notifications/{notification_id}",
            headers={"Authorization": f"Bearer {token_b}"},
        )

    assert res.status_code == 404


# schedule_ticket_notifications 단위 테스트

# 미래 공연 티켓 등록 시 day_before + concert_day 알림 생성 테스트
@pytest.mark.asyncio
async def test_schedule_creates_notifications_for_future_concert():
    concert_id = await _create_concert("PF_SCHED_FUTURE_001", _make_future_xml("PF_SCHED_FUTURE_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))

    async with AsyncSessionLocal() as db:
        result = await db.execute(
            select(Notification).where(Notification.user_id == user_id)
        )
        notifications = result.scalars().all()

    types = {n.type.value for n in notifications}
    assert "day_before" in types
    assert "concert_day" in types
    assert all(n.is_sent is False for n in notifications)


# 여러 날짜에 걸친 공연(페스티벌 등)은 concert.start_date(첫날)이 아니라 티켓의
# attended_date(실제 관람일) 기준으로 day_before/concert_day가 잡혀야 함
@pytest.mark.asyncio
async def test_schedule_uses_attended_date_over_concert_start_date():
    # 2030-06-01 ~ 2030-06-30 (한 달짜리 공연)
    concert_id = await _create_concert("PF_SCHED_ATTEND_001", _make_future_xml("PF_SCHED_ATTEND_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    ticket_id = await _create_ticket(concert_id, token)

    # 관람일을 start_date와 다른 날(6/15)로 지정
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            f"/api/v1/tickets/{ticket_id}",
            json={"attended_date": "2030-06-15T00:00:00Z"},
            headers=headers,
        )

    notifications = {
        n["type"]: n["scheduled_at"] for n in await _get_notifications_from_db(token)
    }
    concert_day_at = datetime.fromisoformat(notifications["concert_day"])
    day_before_at = datetime.fromisoformat(notifications["day_before"])

    # concert.start_date(6/1) 기준이 아니라 attended_date(6/15) 기준이어야 함
    assert concert_day_at.date() == datetime(2030, 6, 15, tzinfo=timezone.utc).date()
    assert day_before_at.date() == datetime(2030, 6, 14, tzinfo=timezone.utc).date()


# 과거 공연 티켓 등록 시 알림 미생성 테스트
@pytest.mark.asyncio
async def test_schedule_creates_no_notifications_for_past_concert():
    concert_id = await _create_concert("PF_SCHED_PAST_001", _make_past_xml("PF_SCHED_PAST_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert res.json() == []


# 티켓 수정 시 기존 미발송 알림 초기화 후 재등록 테스트
@pytest.mark.asyncio
async def test_schedule_resets_on_ticket_update():
    concert_id = await _create_concert("PF_SCHED_RESET_001", _make_future_xml("PF_SCHED_RESET_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.post(
            "/api/v1/tickets", json={"concert_id": concert_id, "awaiting_delivery": True}, headers=headers
        )
    ticket_id = res.json()["id"]

    # 배송일 추가 수정 -> delivery_day 알림 추가 생성 확인
    delivery_date = "2030-05-15"
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            f"/api/v1/tickets/{ticket_id}",
            json={"delivery_date": delivery_date},
            headers=headers,
        )

    types = {n["type"] for n in await _get_notifications_from_db(token)}
    assert "delivery_day" in types


# 알림 설정을 끄면 이미 예약돼있던 미발송 알림도 취소되는지 테스트
# (꺼도 그 전에 예약된 알림이 그대로 발송되던 버그 회귀 방지)
@pytest.mark.asyncio
async def test_disabling_delivery_setting_cancels_pending_notification():
    concert_id = await _create_concert("PF_SCHED_TOGGLE_001", _make_future_xml("PF_SCHED_TOGGLE_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.post(
            "/api/v1/tickets",
            json={"concert_id": concert_id, "delivery_date": "2030-05-15T00:00:00Z", "awaiting_delivery": True},
            headers=headers,
        )
    assert "delivery_day" in {n["type"] for n in await _get_notifications_from_db(token)}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        settings_res = await ac.patch(
            "/api/v1/settings",
            json={"notification_settings": {"delivery": False}},
            headers=headers,
        )

    assert settings_res.status_code == 200
    assert "delivery_day" not in {n["type"] for n in await _get_notifications_from_db(token)}


# process_pending_notifications 단위 테스트

# 기한 도래 + fcm_token 있는 미발송 알림 -> FCM 발송 및 is_sent=True 테스트
@pytest.mark.asyncio
async def test_process_pending_notifications_sends_fcm():
    concert_id = await _create_concert("PF_PROC_FCM_001", _make_future_xml("PF_PROC_FCM_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))

    async with AsyncSessionLocal() as db:
        # fcm_token 설정 및 알림 scheduled_at을 과거로 변경
        await db.execute(update(User).where(User.id == user_id).values(fcm_token="test-fcm-token"))
        await db.execute(
            update(Notification)
            .where(Notification.user_id == user_id)
            .values(scheduled_at=datetime.now(timezone.utc) - timedelta(minutes=5))
        )
        await db.commit()

    with patch("app.services.notification._send_fcm", return_value=_FCM_SENT) as mock_send:
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    assert mock_send.called
    assert all(n.is_sent is True for n in await _get_user_notifications(user_id))


# fcm_token 없는 유저의 알림 -> 푸시 없이 발송 완료 처리(알림함에는 보여야 함)
@pytest.mark.asyncio
async def test_process_pending_notifications_no_token_marks_sent_without_push():
    concert_id = await _create_concert("PF_PROC_NOFCM_001", _make_future_xml("PF_PROC_NOFCM_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    await _make_due(user_id, timedelta(minutes=5))

    with patch("app.services.notification._send_fcm", return_value=_FCM_SENT):
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    assert all(n.is_sent is True for n in await _get_user_notifications(user_id))


# 만료 토큰 -> 알림은 발송 완료 처리, 유저 토큰은 삭제
@pytest.mark.asyncio
async def test_process_pending_notifications_invalid_token_clears_token():
    concert_id = await _create_concert("PF_PROC_BADFCM_001", _make_future_xml("PF_PROC_BADFCM_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    await _set_fcm_token(user_id, f"expired-{uuid.uuid4()}")
    await _make_due(user_id, timedelta(minutes=5))

    with patch("app.services.notification._send_fcm", return_value=_FCM_INVALID_TOKEN):
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    assert all(n.is_sent is True for n in await _get_user_notifications(user_id))
    async with AsyncSessionLocal() as db:
        user = await db.get(User, user_id)
    assert user.fcm_token is None


# 일시 오류 -> 재시도 기한 안이면 미발송으로 남겨 다음 틱에 재시도
@pytest.mark.asyncio
async def test_process_pending_notifications_transient_failure_retries():
    concert_id = await _create_concert("PF_PROC_FAILFCM_001", _make_future_xml("PF_PROC_FAILFCM_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    await _set_fcm_token(user_id, f"valid-{uuid.uuid4()}")
    await _make_due(user_id, timedelta(minutes=5))

    with patch("app.services.notification._send_fcm", return_value=_FCM_FAILED):
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    assert all(n.is_sent is False for n in await _get_user_notifications(user_id))


# 재시도 기한이 지난 알림 -> 푸시 없이 발송 완료 처리(한참 늦은 푸시 방지)
@pytest.mark.asyncio
async def test_process_pending_notifications_stale_marks_sent_without_push():
    concert_id = await _create_concert("PF_PROC_STALE_001", _make_future_xml("PF_PROC_STALE_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    fcm_token = f"valid-{uuid.uuid4()}"
    await _set_fcm_token(user_id, fcm_token)
    await _make_due(user_id, timedelta(hours=2))

    with patch("app.services.notification._send_fcm", return_value=_FCM_SENT) as mock_send:
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    # 다른 테스트가 남긴 미발송 알림도 같이 처리되므로 이 유저 토큰으로 호출됐는지만 확인
    assert all(call.args[0] != fcm_token for call in mock_send.call_args_list)
    assert all(n.is_sent is True for n in await _get_user_notifications(user_id))


# 미래 예약 알림 -> 기한 미도래로 발송 안 됨 테스트
@pytest.mark.asyncio
async def test_process_pending_notifications_skips_future_scheduled():
    concert_id = await _create_concert("PF_PROC_FUTURE_001", _make_future_xml("PF_PROC_FUTURE_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))

    # fcm_token 설정 (scheduled_at은 미래 그대로 유지)
    fcm_token = f"valid-{uuid.uuid4()}"
    await _set_fcm_token(user_id, fcm_token)

    with patch("app.services.notification._send_fcm", return_value=_FCM_SENT) as mock_send:
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    assert all(call.args[0] != fcm_token for call in mock_send.call_args_list)
    assert all(n.is_sent is False for n in await _get_user_notifications(user_id))


# notification_settings 반영 테스트

# delivery=False 시 배송 알림 미생성 테스트
@pytest.mark.asyncio
async def test_delivery_notification_skipped_when_setting_off():
    concert_id = await _create_concert("PF_NOTIF_DEL_OFF_001", _make_future_xml("PF_NOTIF_DEL_OFF_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/settings",
            json={"notification_settings": {"delivery": False, "day_before": True, "concert_day": True}},
            headers=headers,
        )
        await ac.post(
            "/api/v1/tickets",
            json={"concert_id": concert_id, "delivery_date": "2030-05-15"},
            headers=headers,
        )

    types = {n["type"] for n in await _get_notifications_from_db(token)}
    assert "delivery_day" not in types
    assert "day_before" in types
    assert "concert_day" in types


# day_before/concert_day=False 시 공연 전/당일 알림 미생성 테스트
@pytest.mark.asyncio
async def test_before_concert_notification_skipped_when_setting_off():
    concert_id = await _create_concert("PF_NOTIF_BEFORE_OFF_001", _make_future_xml("PF_NOTIF_BEFORE_OFF_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/settings",
            json={"notification_settings": {"delivery": True, "day_before": False, "concert_day": False}},
            headers=headers,
        )
        await ac.post("/api/v1/tickets", json={"concert_id": concert_id}, headers=headers)
        res = await ac.get("/api/v1/notifications", headers=headers)

    assert res.json() == []


# day_before만 False일 때 당일 알림만 생성되는 테스트
@pytest.mark.asyncio
async def test_day_before_off_concert_day_on_only_generates_concert_day():
    concert_id = await _create_concert("PF_NOTIF_DAYBEFORE_OFF_001", _make_future_xml("PF_NOTIF_DAYBEFORE_OFF_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/settings",
            json={"notification_settings": {"day_before": False, "concert_day": True}},
            headers=headers,
        )
        await ac.post("/api/v1/tickets", json={"concert_id": concert_id}, headers=headers)

    types = {n["type"] for n in await _get_notifications_from_db(token)}
    assert "day_before" not in types
    assert "concert_day" in types


# 모든 알림 off 시 알림 미생성 테스트
@pytest.mark.asyncio
async def test_all_notifications_skipped_when_all_settings_off():
    concert_id = await _create_concert("PF_NOTIF_ALL_OFF_001", _make_future_xml("PF_NOTIF_ALL_OFF_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/settings",
            json={"notification_settings": {"delivery": False, "day_before": False, "concert_day": False}},
            headers=headers,
        )
        await ac.post(
            "/api/v1/tickets",
            json={"concert_id": concert_id, "delivery_date": "2030-05-15"},
            headers=headers,
        )
        res = await ac.get("/api/v1/notifications", headers=headers)

    assert res.json() == []


# 설정 변경 후 티켓 수정 시 재스케줄 반영 테스트
@pytest.mark.asyncio
async def test_notification_reschedule_respects_updated_settings():
    concert_id = await _create_concert("PF_NOTIF_RESCHED_001", _make_future_xml("PF_NOTIF_RESCHED_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        create_res = await ac.post("/api/v1/tickets", json={"concert_id": concert_id}, headers=headers)
        ticket_id = create_res.json()["id"]

        # 알림 생성 확인
        assert len(await _get_notifications_from_db(token)) >= 2

        # day_before/concert_day off로 변경 후 티켓 수정 (재스케줄 트리거)
        await ac.patch(
            "/api/v1/settings",
            json={"notification_settings": {"delivery": True, "day_before": False, "concert_day": False}},
            headers=headers,
        )
        await ac.patch(f"/api/v1/tickets/{ticket_id}", json={"seat_type": "VIP"}, headers=headers)

    assert await _get_notifications_from_db(token) == []


# ticketing_day 알림 테스트

_LLM_API_KEY = "test-llm-key"


def _llm_headers():
    return {"Authorization": f"Bearer {_LLM_API_KEY}"}


# 찜 공연에 ticketing_date 수신 → 팔로워에게 TICKETING_DAY 알림 생성
@pytest.mark.asyncio
async def test_ticketing_day_notification_for_concert_follower():
    concert_id = await _create_concert("PF_TICK_NOTIF_001", _make_future_xml("PF_TICK_NOTIF_001"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    # 공연 찜
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )

    # ticketing_date 수신
    with patch("app.core.deps.settings") as mock_settings:
        mock_settings.LLM_EXTRACT_API_KEY = _LLM_API_KEY
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            await ac.post(
                f"/api/v1/concerts/{concert_id}/crawl-result",
                json={"ticketing_date": "2030-04-15"},
                headers=_llm_headers(),
            )

    types = {n["type"] for n in await _get_notifications_from_db(token)}
    assert "ticketing_day" in types


# 찜 안 한 유저에게는 TICKETING_DAY 알림 미생성
@pytest.mark.asyncio
async def test_ticketing_day_notification_not_for_non_follower():
    concert_id = await _create_concert("PF_TICK_NOTIF_002", _make_future_xml("PF_TICK_NOTIF_002"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    # 찜 안 함 (concert_follow 미설정)

    with patch("app.core.deps.settings") as mock_settings:
        mock_settings.LLM_EXTRACT_API_KEY = _LLM_API_KEY
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            await ac.post(
                f"/api/v1/concerts/{concert_id}/crawl-result",
                json={"ticketing_date": "2030-04-15"},
                headers=_llm_headers(),
            )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers=headers)

    types = {n["type"] for n in res.json()}
    assert "ticketing_day" not in types


# 이미 지난 ticketing_date → 알림 미생성
@pytest.mark.asyncio
async def test_ticketing_day_notification_past_date_skipped():
    concert_id = await _create_concert("PF_TICK_NOTIF_003", _make_future_xml("PF_TICK_NOTIF_003"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )

    with patch("app.core.deps.settings") as mock_settings:
        mock_settings.LLM_EXTRACT_API_KEY = _LLM_API_KEY
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            await ac.post(
                f"/api/v1/concerts/{concert_id}/crawl-result",
                json={"ticketing_date": "2000-01-01"},  # 과거 날짜
                headers=_llm_headers(),
            )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers=headers)

    types = {n["type"] for n in res.json()}
    assert "ticketing_day" not in types


# ticketing_date 두 번 수신 → 알림 중복 없음 (이전 미발송 삭제 후 재생성)
@pytest.mark.asyncio
async def test_ticketing_day_notification_no_duplicate_on_resend():
    concert_id = await _create_concert("PF_TICK_NOTIF_004", _make_future_xml("PF_TICK_NOTIF_004"))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch(
            "/api/v1/social/concerts",
            json={"concerts": [{"concert_id": concert_id}]},
            headers=headers,
        )

    with patch("app.core.deps.settings") as mock_settings:
        mock_settings.LLM_EXTRACT_API_KEY = _LLM_API_KEY
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            await ac.post(
                f"/api/v1/concerts/{concert_id}/crawl-result",
                json={"ticketing_date": "2030-04-15"},
                headers=_llm_headers(),
            )
            await ac.post(
                f"/api/v1/concerts/{concert_id}/crawl-result",
                json={"ticketing_date": "2030-04-20"},  # 날짜 변경 재전송
                headers=_llm_headers(),
            )

    notifications = await _get_notifications_from_db(token)
    ticketing_notifs = [n for n in notifications if n["type"] == "ticketing_day"]
    assert len(ticketing_notifs) == 1  # 중복 없이 최신 날짜 1개만


# 꺼둔 알림을 다시 켜면 이미 등록된 티켓 기준으로 예약 알림이 되살아남
@pytest.mark.asyncio
async def test_reenabling_day_before_restores_ticket_notification():
    kopis_id = f"PF_REENABLE_{uuid.uuid4().hex[:8]}"
    concert_id = await _create_concert(kopis_id, _make_future_xml(kopis_id))
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}
    await _create_ticket(concert_id, token)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch("/api/v1/settings", json={"notification_settings": {"day_before": False}}, headers=headers)
        off_types = {n["type"] for n in await _get_notifications_from_db(token)}
        await ac.patch("/api/v1/settings", json={"notification_settings": {"day_before": True}}, headers=headers)

    assert "day_before" not in off_types
    assert "day_before" in {n["type"] for n in await _get_notifications_from_db(token)}


# 티켓팅 알림을 다시 켜면 찜한 공연 중 티켓팅일이 안 지난 것의 알림이 되살아남
@pytest.mark.asyncio
async def test_reenabling_ticketing_restores_followed_concert_notification():
    from app.models.concert import Concert

    kopis_id = f"PF_REENABLE_TK_{uuid.uuid4().hex[:8]}"
    concert_id = await _create_concert(kopis_id, _make_future_xml(kopis_id))
    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Concert)
            .where(Concert.id == uuid.UUID(concert_id))
            .values(ticketing_date=datetime(2030, 4, 15, tzinfo=timezone.utc))
        )
        await db.commit()
    token = await _get_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        await ac.patch("/api/v1/social/concerts", json={"concerts": [{"concert_id": concert_id}]}, headers=headers)
        await ac.patch("/api/v1/settings", json={"notification_settings": {"ticketing": False}}, headers=headers)
        await ac.patch("/api/v1/settings", json={"notification_settings": {"ticketing": True}}, headers=headers)

    notifications = await _get_notifications_from_db(token)
    assert [n["type"] for n in notifications].count("ticketing_day") == 1


# 알림 목록은 limit만큼만 내려줌
@pytest.mark.asyncio
async def test_list_notifications_respects_limit():
    kopis_id = f"PF_NOTIF_LIMIT_{uuid.uuid4().hex[:8]}"
    concert_id = await _create_concert(kopis_id, _make_future_xml(kopis_id))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    async with AsyncSessionLocal() as db:
        await db.execute(update(Notification).where(Notification.user_id == user_id).values(is_sent=True))
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", params={"limit": 1}, headers={"Authorization": f"Bearer {token}"})

    assert res.status_code == 200
    assert len(res.json()) == 1


# 알림함 개선 - 목록에 공연 정보, 모두 읽음, 안 읽은 수, 본문 문구, 오래된 알림 정리

# 유저의 알림을 전부 발송된 상태로 만듦(목록/안 읽은 수는 발송된 것만 셈)
async def _mark_all_sent(user_id: uuid.UUID) -> None:
    async with AsyncSessionLocal() as db:
        await db.execute(update(Notification).where(Notification.user_id == user_id).values(is_sent=True))
        await db.commit()


# 티켓 알림은 concert_id가 저장돼 있지 않아도 목록에선 티켓의 공연 id/포스터가 붙음
@pytest.mark.asyncio
async def test_list_notifications_includes_concert_of_ticket():
    concert_id = await _create_concert("PF_NOTIF_CONCERT_001", _make_future_xml("PF_NOTIF_CONCERT_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    await _mark_all_sent(uuid.UUID(await _get_user_id(token)))

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.get("/api/v1/notifications", headers={"Authorization": f"Bearer {token}"})

    items = res.json()
    assert items and all(n["concert_id"] == concert_id for n in items)
    assert all("poster_url" in n for n in items)


@pytest.mark.asyncio
async def test_unread_count_and_read_all():
    concert_id = await _create_concert("PF_NOTIF_READALL_001", _make_future_xml("PF_NOTIF_READALL_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    headers = {"Authorization": f"Bearer {token}"}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        # 아직 발송 전인 알림은 세지 않음
        assert (await ac.get("/api/v1/notifications/unread-count", headers=headers)).json() == {"count": 0}
        await _mark_all_sent(uuid.UUID(await _get_user_id(token)))
        count = (await ac.get("/api/v1/notifications/unread-count", headers=headers)).json()["count"]
        assert count >= 2

        res = await ac.patch("/api/v1/notifications/read-all", headers=headers)
        assert res.status_code == 200
        assert res.json() == {"updated": count}
        assert (await ac.get("/api/v1/notifications/unread-count", headers=headers)).json() == {"count": 0}
        assert all(n["is_read"] for n in (await ac.get("/api/v1/notifications", headers=headers)).json())


# 전날/당일 알림 본문에 시각·짧은 공연장명이 들어감
@pytest.mark.asyncio
async def test_reminder_body_includes_venue():
    concert_id = await _create_concert("PF_NOTIF_BODY_001", _make_future_xml("PF_NOTIF_BODY_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)

    bodies = {n.type.value: n.body for n in await _get_user_notifications(uuid.UUID(await _get_user_id(token)))}
    assert bodies["day_before"] == "내일 테스트공연장에서 공연이 있어요."
    assert bodies["concert_day"] == "오늘 테스트공연장에서 공연이 있어요."


def test_notification_body_helpers():
    from types import SimpleNamespace

    from app.services.notification import concert_reminder_body, new_concert_body, ticketing_day_body

    assert concert_reminder_body("내일", "19:00", "올림픽공원 (올림픽홀)") == "내일 19:00 올림픽공원에서 공연이 있어요."
    assert concert_reminder_body("오늘", None, None) == "오늘 공연이 있어요."

    # 20:00 KST 오픈, 그날 단계명이 있으면 단계명과 조사(받침 없음 → 가)
    concert = SimpleNamespace(
        ticketing_date=datetime(2026, 11, 24, 11, 0, tzinfo=timezone.utc),
        ticketing_phases=[{"date": "2026-11-24", "phase": "팬클럽 선예매"}, {"date": "2026-11-26", "phase": "일반예매"}],
    )
    assert ticketing_day_body(concert) == "오늘 20:00 팬클럽 선예매가 열려요! 미리 준비하세요."
    # 시각을 모르는 날(UTC 자정 = KST 09:00 저장)은 시각을 빼고, 단계가 없으면 "티켓팅"(받침 있음 → 이)
    concert = SimpleNamespace(ticketing_date=datetime(2026, 11, 10, tzinfo=timezone.utc), ticketing_phases=None)
    assert ticketing_day_body(concert) == "오늘 티켓팅이 열려요! 미리 준비하세요."

    concert = SimpleNamespace(start_date=datetime(2026, 12, 31, tzinfo=timezone.utc), venue="잠실학생체육관 (본관)")
    assert new_concert_body("NELL", concert) == "NELL의 새 공연이 등록됐어요 · 12.31 잠실학생체육관"


# 발송된 지 30일 넘고 공연도 끝난 지 30일 넘은 알림만 지움
@pytest.mark.asyncio
async def test_cleanup_old_notifications():
    from app.models.concert import Concert
    from app.services.notification import cleanup_old_notifications

    concert_id = await _create_concert("PF_NOTIF_CLEAN_001", _make_future_xml("PF_NOTIF_CLEAN_001"))
    token = await _get_token()
    await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    await _mark_all_sent(user_id)
    await _make_due(user_id, timedelta(days=40))

    async with AsyncSessionLocal() as db:
        # 공연이 아직 안 끝났으면(2030년) 오래된 알림이어도 남김
        await cleanup_old_notifications(db)
    assert await _get_user_notifications(user_id)

    async with AsyncSessionLocal() as db:
        await db.execute(
            update(Concert)
            .where(Concert.id == uuid.UUID(concert_id))
            .values(end_date=datetime.now(timezone.utc) - timedelta(days=31))
        )
        await db.commit()
        await cleanup_old_notifications(db)
    async with AsyncSessionLocal() as db:
        left = (await db.execute(select(Notification).where(Notification.user_id == user_id))).scalars().all()
    assert left == []


# 푸시 data - 앱이 누른 푸시에서 이동할 곳을 고르는 값
@pytest.mark.asyncio
async def test_push_includes_target_data():
    concert_id = await _create_concert("PF_PUSH_DATA_001", _make_future_xml("PF_PUSH_DATA_001"))
    token = await _get_token()
    ticket_id = await _create_ticket(concert_id, token)
    user_id = uuid.UUID(await _get_user_id(token))
    fcm_token = f"valid-{uuid.uuid4()}"
    await _set_fcm_token(user_id, fcm_token)
    await _make_due(user_id, timedelta(minutes=5))

    with patch("app.services.notification._send_fcm", return_value=_FCM_SENT) as mock_send:
        async with AsyncSessionLocal() as db:
            await process_pending_notifications(db)

    calls = [c for c in mock_send.call_args_list if c.args[0] == fcm_token]
    assert calls
    notif_ids = {str(n.id) for n in await _get_user_notifications(user_id)}
    for call in calls:
        data = call.args[3]
        assert data["notification_id"] in notif_ids
        assert data["ticket_id"] == ticket_id
        assert data["title"] == call.args[1]
        # 티켓 알림은 공연 id가 저장돼 있지 않아 키를 뺌(FCM data는 문자열만 받음)
        assert "concert_id" not in data
        assert all(isinstance(v, str) for v in data.values())
