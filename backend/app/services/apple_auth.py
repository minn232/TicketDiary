"""Native iOS Sign in with Apple. Only server-verified Apple subjects identify users."""
import secrets
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx
import jwt
from cryptography.fernet import Fernet, InvalidToken
from fastapi import HTTPException
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.models.user import User, UserRole
from app.models.refresh_token import RefreshToken
from app.schemas.auth import AppleLoginRequest

_ISSUER = "https://appleid.apple.com"
_jwks: dict = {}
_jwks_until = 0.0


def _unavailable() -> HTTPException:
    return HTTPException(503, "Apple 로그인에 연결하지 못했어요. 잠시 후 다시 시도해 주세요.")


def _cipher() -> Fernet:
    try:
        return Fernet(settings.APPLE_TOKEN_ENCRYPTION_KEY.encode())
    except (ValueError, TypeError):
        raise _unavailable() from None


def _client_secret() -> str:
    if not all((settings.APPLE_CLIENT_ID, settings.APPLE_TEAM_ID,
                settings.APPLE_KEY_ID, settings.APPLE_PRIVATE_KEY_PATH)):
        raise _unavailable()
    try:
        key = Path(settings.APPLE_PRIVATE_KEY_PATH).read_text()
        now = int(time.time())
        return jwt.encode({"iss": settings.APPLE_TEAM_ID, "iat": now,
                           "exp": now + 300, "aud": _ISSUER,
                           "sub": settings.APPLE_CLIENT_ID}, key,
                          algorithm="ES256", headers={"kid": settings.APPLE_KEY_ID})
    except (OSError, ValueError, jwt.PyJWTError):
        raise _unavailable() from None


def create_challenge() -> dict:
    # Check configuration before presenting the native consent sheet.
    _client_secret()
    _cipher()
    nonce = secrets.token_urlsafe(32)
    challenge = jwt.encode({"purpose": "apple-login", "nonce": nonce,
                            "exp": int(time.time()) + 600},
                           settings.SECRET_KEY, algorithm="HS256")
    return {"nonce": nonce, "challenge": challenge}


def _challenge_nonce(challenge: str) -> str:
    try:
        data = jwt.decode(challenge, settings.SECRET_KEY, algorithms=["HS256"],
                          options={"require": ["exp", "nonce", "purpose"]})
        if data["purpose"] != "apple-login" or not isinstance(data["nonce"], str):
            raise ValueError()
        return data["nonce"]
    except (jwt.PyJWTError, ValueError):
        raise HTTPException(400, "Apple 로그인을 처음부터 다시 시도해 주세요.") from None


async def _apple_request(path: str, data: dict) -> dict:
    payload = {"client_id": settings.APPLE_CLIENT_ID,
               "client_secret": _client_secret(), **data}
    try:
        async with httpx.AsyncClient(timeout=10) as client:
            response = await client.post(f"{_ISSUER}/auth/{path}", data=payload)
        if path == "revoke" and response.status_code == 200:
            return {}
        result = response.json()
    except (httpx.HTTPError, ValueError):
        raise _unavailable() from None
    if response.status_code != 200:
        if isinstance(result, dict) and result.get("error") == "invalid_grant":
            raise HTTPException(401, "Apple 인증이 만료되었어요. 다시 로그인해 주세요.")
        raise _unavailable()
    if not isinstance(result, dict):
        raise _unavailable()
    return result


async def _verify_identity(token: str, nonce: str | None = None) -> dict:
    global _jwks, _jwks_until
    try:
        header = jwt.get_unverified_header(token)
        if header.get("alg") != "RS256" or not header.get("kid"):
            raise ValueError()
        if time.monotonic() >= _jwks_until or header["kid"] not in _jwks:
            async with httpx.AsyncClient(timeout=10) as client:
                response = await client.get(f"{_ISSUER}/auth/keys")
                response.raise_for_status()
            _jwks = {key["kid"]: key for key in response.json()["keys"]}
            _jwks_until = time.monotonic() + 3600
        key = jwt.PyJWK.from_dict(_jwks[header["kid"]]).key
        claims = jwt.decode(token, key, algorithms=["RS256"], audience=settings.APPLE_CLIENT_ID,
                            issuer=_ISSUER, options={"require": ["exp", "iat", "iss", "aud", "sub"]})
        if not isinstance(claims["sub"], str) or not claims["sub"]:
            raise ValueError()
        if nonce is not None and not secrets.compare_digest(str(claims.get("nonce", "")), nonce):
            raise ValueError()
        return claims
    except httpx.HTTPError:
        raise _unavailable() from None
    except (jwt.PyJWTError, KeyError, ValueError, TypeError):
        raise HTTPException(401, "Apple 인증 정보를 확인하지 못했어요. 다시 로그인해 주세요.") from None


async def apple_login(db: AsyncSession, body: AppleLoginRequest, guest: User | None = None) -> User:
    if guest is not None and guest.role != UserRole.GUEST:
        raise HTTPException(403, "게스트 계정만 Apple 계정으로 전환할 수 있어요.")
    nonce = _challenge_nonce(body.challenge)
    cipher = _cipher()
    # Apple consumes this authorization code once. Replays cannot issue another app session.
    tokens = await _apple_request("token", {"grant_type": "authorization_code", "code": body.code})
    claims = await _verify_identity(tokens.get("id_token", ""), nonce)
    refresh_token = tokens.get("refresh_token")
    if not isinstance(refresh_token, str) or not refresh_token:
        raise _unavailable()
    result = await db.execute(select(User).where(User.apple_id == claims["sub"]))
    existing = result.scalar_one_or_none()
    if guest is not None and existing is not None:
        raise HTTPException(409, "이미 가입된 Apple 계정이에요. 게스트 기록은 유지됩니다. 기존 계정으로 로그인하려면 다시 시도하고 ‘옮기지 않기’를 선택해 주세요.")
    user = existing or guest
    if user is None:
        user = User(role=UserRole.APPLE_USER)
        db.add(user)
    elif guest is not None:
        # Serialise competing guest upgrades, and re-read role after acquiring the lock.
        result = await db.execute(select(User).where(User.id == guest.id)
                                  .with_for_update().execution_options(populate_existing=True))
        user = result.scalar_one()
        if user.role != UserRole.GUEST:
            raise HTTPException(409, "이미 다른 계정으로 전환되었어요. 다시 로그인해 주세요.")
    user.apple_id = claims["sub"]
    user.role = UserRole.APPLE_USER
    user.apple_refresh_token = cipher.encrypt(refresh_token.encode()).decode()
    user.apple_verified_at = datetime.now(timezone.utc)
    user.apple_revoked = False
    # Apple supplies the name on first consent only. Preserve any existing app nickname.
    if not user.nickname and body.full_name and body.full_name.strip():
        user.nickname = body.full_name.strip()[:50]
    try:
        await db.commit()
    except IntegrityError:
        await db.rollback()
        raise HTTPException(409, "다른 로그인 요청이 먼저 완료됐어요. 다시 로그인해 주세요.") from None
    await db.refresh(user)
    return user


def _refresh_token(user: User) -> str:
    try:
        return _cipher().decrypt((user.apple_refresh_token or "").encode()).decode()
    except (InvalidToken, UnicodeError):
        raise _unavailable() from None


async def revoke_apple_access(user: User) -> None:
    # Apple's revoke endpoint is idempotent, including an already invalid token.
    await _apple_request("revoke", {"token": _refresh_token(user), "token_type_hint": "refresh_token"})


async def ensure_apple_access(db: AsyncSession, user: User) -> None:
    """Check consent at most daily on authenticated use, including session refresh.

    Temporary Apple/network errors don't destroy sessions. Explicit invalid_grant does.
    """
    if user.role != UserRole.APPLE_USER:
        return
    if user.apple_revoked:
        raise HTTPException(401, "Apple 계정으로 다시 로그인해 주세요.")
    now = datetime.now(timezone.utc)
    if user.apple_verified_at and now - user.apple_verified_at < timedelta(days=1):
        return
    try:
        tokens = await _apple_request("token", {"grant_type": "refresh_token", "refresh_token": _refresh_token(user)})
    except HTTPException as error:
        if error.status_code == 401:
            user.apple_revoked = True
            user.fcm_token = None
            await db.execute(update(RefreshToken).where(RefreshToken.user_id == user.id).values(revoked=True))
            await db.commit()
        raise
    claims = await _verify_identity(tokens.get("id_token", ""))
    if claims["sub"] != user.apple_id:
        raise HTTPException(401, "Apple 계정으로 다시 로그인해 주세요.")
    if tokens.get("refresh_token"):
        user.apple_refresh_token = _cipher().encrypt(tokens["refresh_token"].encode()).decode()
    user.apple_verified_at = now
    await db.flush()
