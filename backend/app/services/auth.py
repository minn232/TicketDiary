import hashlib
import logging
from uuid import UUID

import httpx
from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.models.user import User, UserRole
from app.services.ticket import delete_unreferenced_images, list_user_image_urls

logger = logging.getLogger(__name__)

_KAKAO_TOKEN_URL = "https://kauth.kakao.com/oauth/token"
_KAKAO_USER_INFO_URL = "https://kapi.kakao.com/v2/user/me"
_KAKAO_UNLINK_URL = "https://kapi.kakao.com/v1/user/unlink"


# 기기 ID를 해싱하여 고유한 게스트 토큰 생성
def _hash_device_id(device_id: str) -> str:
    return hashlib.sha256(device_id.encode()).hexdigest()


# 게스트 로그인
async def guest_login(db: AsyncSession, device_id: str) -> User:
    guest_token = _hash_device_id(device_id)

    result = await db.execute(select(User).where(User.guest_token == guest_token))
    user = result.scalar_one_or_none()

    if user is not None:
        # 이미 카카오 계정으로 마이그레이션된 경우
        if user.role != UserRole.GUEST:
            raise HTTPException(status_code=403, detail="이미 로그인 계정으로 연동된 기기입니다.")
        return user

    user = User(guest_token=guest_token, role=UserRole.GUEST)
    db.add(user)
    await db.commit()
    await db.refresh(user)
    return user


# 카카오 인증 코드로 액세스 토큰 교환
async def _exchange_kakao_code(code: str) -> str:
    data = {
        "grant_type": "authorization_code",
        "client_id": settings.KAKAO_REST_API_KEY,
        "redirect_uri": settings.KAKAO_REDIRECT_URI,
        "code": code,
    }
    # 카카오 콘솔에서 Client Secret을 활성화한 경우 필수 (안 보내면 코드와 무관하게
    # invalid_client(KOE010)로 거부됨) - 비활성화 상태면 KAKAO_CLIENT_SECRET이 비어있어 생략됨
    if settings.KAKAO_CLIENT_SECRET:
        data["client_secret"] = settings.KAKAO_CLIENT_SECRET

    async with httpx.AsyncClient() as client:
        response = await client.post(
            _KAKAO_TOKEN_URL,
            data=data,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
    if response.status_code != 200:
        logger.warning(f"카카오 토큰 교환 실패: {response.status_code} {response.text[:200]}")
        raise HTTPException(status_code=400, detail="유효하지 않은 카카오 인증 코드입니다.")
    return response.json()["access_token"]


# 카카오 액세스 토큰으로 사용자 정보 조회
async def _get_kakao_user_info(access_token: str) -> dict:
    async with httpx.AsyncClient() as client:
        response = await client.get(
            _KAKAO_USER_INFO_URL,
            headers={"Authorization": f"Bearer {access_token}"},
        )
    if response.status_code != 200:
        raise HTTPException(status_code=400, detail="카카오 사용자 정보를 가져오는 데 실패했습니다.")
    return response.json()


# 카카오 로그인
async def kakao_login(db: AsyncSession, code: str) -> User:
    access_token = await _exchange_kakao_code(code)
    user_info = await _get_kakao_user_info(access_token)

    kakao_id = str(user_info["id"])
    profile = user_info.get("kakao_account", {}).get("profile", {})
    nickname = profile.get("nickname")
    profile_image_url = profile.get("thumbnail_image_url")

    # 기존 유저인지 확인
    result = await db.execute(select(User).where(User.kakao_id == kakao_id))
    user = result.scalar_one_or_none()

    # 기존 유저가 아니라면 생성. 기존 유저는 비어 있는 프로필만 채움 - 앱에서 바꾼 닉네임/이미지를
    # 재로그인마다 카카오 값으로 되돌리지 않기 위함
    if user is None:
        user = User(
            kakao_id=kakao_id,
            nickname=nickname,
            profile_image_url=profile_image_url,
            role=UserRole.KAKAO_USER,
        )
        db.add(user)
    else:
        if not user.nickname:
            user.nickname = nickname
        if not user.profile_image_url:
            user.profile_image_url = profile_image_url

    await db.commit()
    await db.refresh(user)
    return user


# 게스트 계정 카카오 계정 연동
async def migrate_to_kakao(db: AsyncSession, current_user: User, code: str) -> User:
    access_token = await _exchange_kakao_code(code)
    user_info = await _get_kakao_user_info(access_token)

    kakao_id = str(user_info["id"])

    # 동일한 카카오 계정이 이미 가입된 경우
    result = await db.execute(select(User).where(User.kakao_id == kakao_id))
    if result.scalar_one_or_none():
        raise HTTPException(status_code=409, detail="이미 가입된 카카오 계정입니다.")

    # Apple and Kakao upgrades must not overwrite each other during concurrent requests.
    result = await db.execute(select(User).where(User.id == current_user.id)
                              .with_for_update().execution_options(populate_existing=True))
    current_user = result.scalar_one()
    if current_user.role != UserRole.GUEST:
        raise HTTPException(status_code=409, detail="이미 다른 계정으로 전환되었어요. 다시 로그인해 주세요.")

    # 카카오 계정으로 업데이트. 프로필은 비어 있을 때만 카카오 값으로 채움 - 게스트일 때 앱에서 바꾼
    # 닉네임/이미지를 전환하면서 덮어쓰지 않기 위함(kakao_login과 같은 정책)
    profile = user_info.get("kakao_account", {}).get("profile", {})
    current_user.kakao_id = kakao_id
    if not current_user.nickname:
        current_user.nickname = profile.get("nickname")
    if not current_user.profile_image_url:
        current_user.profile_image_url = profile.get("thumbnail_image_url")
    current_user.role = UserRole.KAKAO_USER

    await db.commit()
    await db.refresh(current_user)
    return current_user


# 유저 ID로 유저 조회
async def get_user_by_id(db: AsyncSession, user_id: str | UUID) -> User | None:
    result = await db.execute(select(User).where(User.id == user_id))
    return result.scalar_one_or_none()


# 카카오 쪽 앱 연결 끊기 - 안 하면 탈퇴 뒤에도 카카오 계정 설정에 이 앱이 "연결된 서비스"로 남음.
# 앱 어드민 키 방식이라 로그인 때 받은 액세스 토큰을 보관할 필요가 없음. 실패해도 탈퇴는 이미 끝난
# 상태라 예외를 던지지 않고 로그만 남김(사용자가 카카오 설정에서 직접 해제 가능)
async def _unlink_kakao(kakao_id: str) -> None:
    if not settings.KAKAO_ADMIN_KEY:
        logger.info("KAKAO_ADMIN_KEY 미설정, 카카오 연결 끊기 건너뜀")
        return
    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            response = await client.post(
                _KAKAO_UNLINK_URL,
                headers={"Authorization": f"KakaoAK {settings.KAKAO_ADMIN_KEY}"},
                data={"target_id_type": "user_id", "target_id": kakao_id},
            )
        if response.status_code != 200:
            logger.warning(f"카카오 연결 끊기 실패: {response.status_code} {response.text[:200]}")
    except httpx.HTTPError as e:
        logger.warning(f"카카오 연결 끊기 실패: {type(e).__name__}")


# 회원 탈퇴 - DB는 cascade로 지워지지만 S3 사진은 안 지워져서(공개 URL로 남음) 커밋 뒤 따로 정리.
# 카카오 연결 끊기도 DB 삭제가 끝난 뒤에 함(끊기 실패가 탈퇴를 막지 않게)
async def delete_account(db: AsyncSession, user: User) -> None:
    if user.role == UserRole.APPLE_USER:
        from app.services.apple_auth import revoke_apple_access
        # Keep encrypted credentials and the account if Apple is temporarily unavailable,
        # so the user can retry deletion and we can still revoke their authorization.
        await revoke_apple_access(user)
    image_urls = await list_user_image_urls(db, user.id)
    kakao_id = user.kakao_id
    await db.delete(user)
    await db.commit()
    await delete_unreferenced_images(db, image_urls)
    if kakao_id:
        await _unlink_kakao(kakao_id)


# 회원 프로필(닉네임/프로필 이미지) 수정
async def update_profile(
    db: AsyncSession, user: User, nickname: str | None, profile_image_url: str | None
) -> User:
    if nickname is not None:
        user.nickname = nickname
    if profile_image_url is not None:
        user.profile_image_url = profile_image_url

    await db.commit()
    await db.refresh(user)
    return user
