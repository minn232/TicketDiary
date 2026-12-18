from datetime import datetime, timedelta, timezone
from uuid import UUID

from fastapi import HTTPException
from sqlalchemy import delete, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.security import generate_refresh_token, hash_refresh_token
from app.models.refresh_token import RefreshToken
from app.models.user import User


# 유저용 리프레시 토큰 신규 발급 (원문은 이번 호출에서만 반환, DB엔 해시만 저장)
async def issue_refresh_token(db: AsyncSession, user_id: UUID, commit: bool = True) -> str:
    token = generate_refresh_token()
    expires_at = datetime.now(timezone.utc) + timedelta(days=settings.REFRESH_TOKEN_EXPIRE_DAYS)

    db.add(RefreshToken(
        user_id=user_id,
        token_hash=hash_refresh_token(token),
        expires_at=expires_at,
    ))
    if commit:
        await db.commit()
    return token


# 리프레시 토큰 검증 후 회전(rotation): 기존 토큰은 즉시 폐기하고 새 access/refresh 토큰 발급용 유저 반환
# 위조/만료/이미 사용(폐기)된 토큰은 401 — 탈취된 토큰의 재사용 시도를 감지하기 위함.
# 행 잠금으로 같은 토큰의 동시 요청을 직렬화 - 없으면 둘 다 revoked=False를 보고 둘 다 새 토큰을 받음
async def rotate_refresh_token(db: AsyncSession, token: str) -> tuple[User, str]:
    token_hash = hash_refresh_token(token)
    result = await db.execute(
        select(RefreshToken).where(RefreshToken.token_hash == token_hash).with_for_update()
    )
    stored = result.scalar_one_or_none()

    if stored is None or stored.revoked or stored.expires_at < datetime.now(timezone.utc):
        raise HTTPException(status_code=401, detail="유효하지 않은 리프레시 토큰입니다.")

    user = await db.get(User, stored.user_id)
    if user is None:
        raise HTTPException(status_code=401, detail="존재하지 않는 유저입니다.")

    from app.services.apple_auth import ensure_apple_access
    await ensure_apple_access(db, user)

    stored.revoked = True
    new_token = await issue_refresh_token(db, user.id, commit=False)
    await db.commit()
    return user, new_token


# 로그아웃: 해당 리프레시 토큰 폐기 (이미 없거나 폐기된 토큰이어도 조용히 통과 — 로그아웃은 항상 성공해야 함).
# FCM 토큰도 지워 로그아웃한 폰으로 푸시가 안 가게 함(로그인 상태인 다른 기기는 앱을 켤 때 다시 등록됨)
async def revoke_refresh_token(db: AsyncSession, token: str) -> None:
    token_hash = hash_refresh_token(token)
    result = await db.execute(select(RefreshToken).where(RefreshToken.token_hash == token_hash))
    stored = result.scalar_one_or_none()
    if stored is not None and not stored.revoked:
        stored.revoked = True
        await db.execute(update(User).where(User.id == stored.user_id).values(fcm_token=None))
        await db.commit()


# 만료·폐기된 리프레시 토큰 정리(매일) - 둘 다 재발급 시 401이라 남겨둘 이유가 없고 계속 쌓이기만 함
async def cleanup_refresh_tokens(db: AsyncSession) -> int:
    result = await db.execute(
        delete(RefreshToken).where(
            or_(RefreshToken.revoked.is_(True), RefreshToken.expires_at < datetime.now(timezone.utc))
        )
    )
    await db.commit()
    return result.rowcount
