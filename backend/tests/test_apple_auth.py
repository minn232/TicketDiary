"""Apple 로그인 서버 로직 테스트. Apple 응답과 DB 세션은 mock이지만, tests/conftest.py의 로컬 DB 초기화 픽스처는 다른 테스트처럼 적용됨."""
import json
import time
import uuid
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, MagicMock

import httpx
import jwt
import pytest
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from cryptography.hazmat.primitives.serialization import Encoding, PrivateFormat, NoEncryption
from fastapi import HTTPException

from app.services import apple_auth as apple
from app.models.user import User, UserRole
from app.schemas.auth import AppleLoginRequest


@pytest.fixture(autouse=True)
def configuration(monkeypatch, tmp_path):
    key = ec.generate_private_key(ec.SECP256R1())
    file = tmp_path / 'test.p8'
    file.write_bytes(key.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption()))
    monkeypatch.setattr(apple.settings, 'APPLE_PRIVATE_KEY_PATH', str(file))
    monkeypatch.setattr(apple.settings, 'APPLE_TEAM_ID', 'TESTTEAM')
    monkeypatch.setattr(apple.settings, 'APPLE_KEY_ID', 'TESTKEY')
    monkeypatch.setattr(apple.settings, 'APPLE_CLIENT_ID', 'com.TicketDiary.TicketDiary')
    monkeypatch.setattr(apple.settings, 'APPLE_TOKEN_ENCRYPTION_KEY', Fernet.generate_key().decode())
    monkeypatch.setattr(apple, '_jwks', {})
    monkeypatch.setattr(apple, '_jwks_until', 0)


@pytest.fixture
def identity(monkeypatch):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    jwk = json.loads(jwt.algorithms.RSAAlgorithm.to_jwk(key.public_key()))
    jwk['kid'] = 'test'
    monkeypatch.setattr(apple, '_jwks', {'test': jwk})
    monkeypatch.setattr(apple, '_jwks_until', time.monotonic() + 3600)
    def sign(**overrides):
        claims = {'sub': 'apple-subject', 'aud': apple.settings.APPLE_CLIENT_ID,
                  'iss': 'https://appleid.apple.com', 'iat': int(time.time()),
                  'exp': int(time.time()) + 300, 'nonce': 'nonce', **overrides}
        return jwt.encode(claims, key, algorithm='RS256', headers={'kid': 'test'})
    return sign


def database(existing=None, guest=None):
    db = MagicMock()
    found = MagicMock()
    found.scalar_one_or_none.return_value = existing
    locked = MagicMock()
    locked.scalar_one.return_value = guest
    db.execute = AsyncMock(side_effect=[found, locked])
    for name in ('commit', 'rollback', 'refresh', 'flush', 'delete'):
        setattr(db, name, AsyncMock())
    return db


def request():
    challenge = apple.create_challenge()
    return AppleLoginRequest(code='one-use-code', challenge=challenge['challenge'], full_name='첫 이름'), challenge['nonce']


def test_challenge_and_client_secret():
    challenge = apple.create_challenge()
    assert apple._challenge_nonce(challenge['challenge']) == challenge['nonce']
    claims = jwt.decode(apple._client_secret(), options={'verify_signature': False})
    assert claims['sub'] == apple.settings.APPLE_CLIENT_ID
    assert claims['iss'] == 'TESTTEAM'
    assert claims['aud'] == 'https://appleid.apple.com'
    assert claims['exp'] - claims['iat'] <= 300


@pytest.mark.parametrize('claims', [
    {'purpose': 'access', 'nonce': 'n', 'exp': int(time.time()) + 300},
    {'purpose': 'apple-login', 'nonce': 'n', 'exp': 1},
    {'purpose': 'apple-login', 'exp': int(time.time()) + 300},
])
def test_invalid_challenges(claims):
    token = jwt.encode(claims, apple.settings.SECRET_KEY, algorithm='HS256')
    with pytest.raises(HTTPException) as error:
        apple._challenge_nonce(token)
    assert error.value.status_code == 400


@pytest.mark.asyncio
async def test_valid_identity(identity):
    assert (await apple._verify_identity(identity(), 'nonce'))['sub'] == 'apple-subject'


@pytest.mark.asyncio
@pytest.mark.parametrize('overrides', [
    {'aud': 'other-app'}, {'iss': 'https://attacker.example'}, {'exp': 1},
    {'nonce': 'wrong'}, {'sub': ''},
])
async def test_reject_wrong_identity(identity, overrides):
    with pytest.raises(HTTPException) as error:
        await apple._verify_identity(identity(**overrides), 'nonce')
    assert error.value.status_code == 401


@pytest.mark.asyncio
async def test_reject_forged_signature(identity):
    token = identity()
    claims = jwt.decode(token, options={'verify_signature': False})
    other_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    forged = jwt.encode(claims, other_key, algorithm='RS256', headers={'kid': 'test'})
    with pytest.raises(HTTPException):
        await apple._verify_identity(forged, 'nonce')


@pytest.mark.asyncio
async def test_new_account_encrypts_revocation_token(identity, monkeypatch):
    body, nonce = request()
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(return_value={
        'id_token': identity(nonce=nonce), 'refresh_token': 'apple-refresh-secret'}))
    db = database()
    user = await apple.apple_login(db, body)
    assert user.role == UserRole.APPLE_USER
    assert user.apple_id == 'apple-subject'
    assert user.nickname == '첫 이름'
    assert user.apple_refresh_token != 'apple-refresh-secret'
    assert apple._refresh_token(user) == 'apple-refresh-secret'
    db.commit.assert_awaited_once()


@pytest.mark.asyncio
async def test_guest_upgrade_preserves_id_and_profile(identity, monkeypatch):
    body, nonce = request()
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(return_value={
        'id_token': identity(nonce=nonce), 'refresh_token': 'refresh'}))
    guest = User(id=uuid.uuid4(), role=UserRole.GUEST, nickname='내 닉네임', guest_token='device')
    db = database(guest=guest)
    user = await apple.apple_login(db, body, guest)
    assert user is guest
    assert user.nickname == '내 닉네임'
    assert user.guest_token == 'device'
    assert user.role == UserRole.APPLE_USER
    db.add.assert_not_called()


@pytest.mark.asyncio
async def test_returning_user_without_first_time_name(identity, monkeypatch):
    body, nonce = request()
    body.full_name = None
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(return_value={
        'id_token': identity(nonce=nonce), 'refresh_token': 'refresh'}))
    existing = User(id=uuid.uuid4(), apple_id='apple-subject', nickname='보존', role=UserRole.APPLE_USER)
    assert await apple.apple_login(database(existing), body) is existing
    assert existing.nickname == '보존'


@pytest.mark.asyncio
async def test_conflict_does_not_change_guest(identity, monkeypatch):
    body, nonce = request()
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(return_value={
        'id_token': identity(nonce=nonce), 'refresh_token': 'refresh'}))
    guest = User(id=uuid.uuid4(), role=UserRole.GUEST, nickname='보존')
    db = database(User(role=UserRole.APPLE_USER))
    with pytest.raises(HTTPException) as error:
        await apple.apple_login(db, body, guest)
    assert error.value.status_code == 409
    assert guest.role == UserRole.GUEST and guest.nickname == '보존'
    db.commit.assert_not_awaited()


@pytest.mark.asyncio
async def test_replayed_code_cannot_issue_session(monkeypatch):
    body, _ = request()
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(side_effect=HTTPException(401, 'invalid_grant')))
    db = database()
    with pytest.raises(HTTPException):
        await apple.apple_login(db, body)
    db.execute.assert_not_awaited()
    db.commit.assert_not_awaited()


@pytest.mark.asyncio
async def test_empty_revocation_response_is_success(monkeypatch):
    client = AsyncMock()
    client.post.return_value = httpx.Response(200, content=b'')
    client.__aenter__.return_value = client
    monkeypatch.setattr(apple.httpx, 'AsyncClient', lambda **_: client)
    assert await apple._apple_request('revoke', {'token': 'secret'}) == {}


@pytest.mark.asyncio
async def test_revocation_uses_decrypted_token(monkeypatch):
    user = User(apple_refresh_token=apple._cipher().encrypt(b'revoke-secret').decode())
    call = AsyncMock(return_value={})
    monkeypatch.setattr(apple, '_apple_request', call)
    await apple.revoke_apple_access(user)
    call.assert_awaited_once_with('revoke', {'token': 'revoke-secret', 'token_type_hint': 'refresh_token'})


@pytest.mark.asyncio
async def test_revoked_consent_disables_sessions(monkeypatch):
    user = User(id=uuid.uuid4(), role=UserRole.APPLE_USER, apple_revoked=False,
                apple_refresh_token=apple._cipher().encrypt(b'refresh').decode(), fcm_token='push')
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(side_effect=HTTPException(401, 'invalid_grant')))
    db = database()
    with pytest.raises(HTTPException):
        await apple.ensure_apple_access(db, user)
    assert user.apple_revoked is True and user.fcm_token is None
    db.commit.assert_awaited_once()


@pytest.mark.asyncio
async def test_temporary_outage_does_not_revoke(monkeypatch):
    user = User(role=UserRole.APPLE_USER, apple_revoked=False,
                apple_refresh_token=apple._cipher().encrypt(b'refresh').decode())
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(side_effect=HTTPException(503, 'temporary')))
    db = database()
    with pytest.raises(HTTPException):
        await apple.ensure_apple_access(db, user)
    assert user.apple_revoked is False
    db.commit.assert_not_awaited()


@pytest.mark.asyncio
async def test_recent_verification_skips_network(monkeypatch):
    call = AsyncMock()
    monkeypatch.setattr(apple, '_apple_request', call)
    user = User(role=UserRole.APPLE_USER, apple_verified_at=datetime.now(timezone.utc))
    await apple.ensure_apple_access(database(), user)
    call.assert_not_awaited()


@pytest.mark.asyncio
async def test_refresh_check_preserves_transaction_lock(identity, monkeypatch):
    user = User(role=UserRole.APPLE_USER, apple_id='apple-subject',
                apple_refresh_token=apple._cipher().encrypt(b'refresh').decode(),
                apple_verified_at=datetime.now(timezone.utc) - timedelta(days=2))
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(return_value={'id_token': identity()}))
    db = database()
    await apple.ensure_apple_access(db, user)
    db.flush.assert_awaited_once()
    db.commit.assert_not_awaited()


@pytest.mark.asyncio
async def test_guest_login_cannot_restore_upgraded_apple_account():
    from app.services.auth import guest_login
    db = database(User(role=UserRole.APPLE_USER))
    with pytest.raises(HTTPException) as error:
        await guest_login(db, 'old-device-id')
    assert error.value.status_code == 403


@pytest.mark.asyncio
async def test_delete_revokes_before_deleting_data(monkeypatch):
    from app.services import auth
    user = User(id=uuid.uuid4(), role=UserRole.APPLE_USER)
    db = database()
    events = []
    async def revoke(_):
        events.append('revoke')
    async def delete(_):
        events.append('delete')
    monkeypatch.setattr(apple, 'revoke_apple_access', revoke)
    monkeypatch.setattr(auth, 'list_user_image_urls', AsyncMock(return_value=[]))
    monkeypatch.setattr(auth, 'delete_unreferenced_images', AsyncMock())
    db.delete.side_effect = delete
    await auth.delete_account(db, user)
    assert events == ['revoke', 'delete']
    db.commit.assert_awaited_once()


@pytest.mark.asyncio
async def test_delete_failure_preserves_revocation_credentials(monkeypatch):
    from app.services import auth
    user = User(id=uuid.uuid4(), role=UserRole.APPLE_USER, apple_refresh_token='encrypted')
    db = database()
    monkeypatch.setattr(apple, 'revoke_apple_access', AsyncMock(side_effect=HTTPException(503, 'retry')))
    with pytest.raises(HTTPException):
        await auth.delete_account(db, user)
    db.delete.assert_not_awaited()
    db.commit.assert_not_awaited()
    assert user.apple_refresh_token == 'encrypted'


@pytest.mark.asyncio
async def test_competing_guest_upgrade_cannot_overwrite_kakao(identity, monkeypatch):
    body, nonce = request()
    monkeypatch.setattr(apple, '_apple_request', AsyncMock(return_value={
        'id_token': identity(nonce=nonce), 'refresh_token': 'refresh'}))
    guest = User(id=uuid.uuid4(), role=UserRole.GUEST)
    already_upgraded = User(id=guest.id, role=UserRole.KAKAO_USER, kakao_id='kakao')
    db = database(guest=already_upgraded)
    with pytest.raises(HTTPException) as error:
        await apple.apple_login(db, body, guest)
    assert error.value.status_code == 409
    assert already_upgraded.role == UserRole.KAKAO_USER
    assert already_upgraded.apple_id is None
    db.commit.assert_not_awaited()


@pytest.mark.asyncio
async def test_http_routes_issue_sessions_and_preserve_migration_user(monkeypatch):
    from fastapi import FastAPI
    from app.api.v1.endpoints import auth as routes
    from app.core.database import get_db
    from app.core.deps import get_current_user
    guest = User(id=uuid.uuid4(), role=UserRole.GUEST)
    member = User(id=guest.id, role=UserRole.APPLE_USER)
    db = database()
    app = FastAPI()
    app.include_router(routes.router, prefix='/auth')
    app.dependency_overrides[get_db] = lambda: db
    app.dependency_overrides[get_current_user] = lambda: guest
    login = AsyncMock(return_value=member)
    monkeypatch.setattr(routes, 'apple_login', login)
    monkeypatch.setattr(routes, 'issue_refresh_token', AsyncMock(return_value='app-refresh'))
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url='http://test') as client:
        challenge = await client.get('/auth/apple/challenge')
        assert challenge.status_code == 200
        body = {'code': 'apple-code', 'challenge': challenge.json()['challenge']}
        response = await client.post('/auth/apple/migrate', json=body)
        assert response.status_code == 200
        assert response.json()['role'] == 'apple_user'
        assert response.json()['user_id'] == str(guest.id)
        assert response.json()['refresh_token'] == 'app-refresh'
        assert login.call_args.kwargs['guest'] is guest
        assert 'apple_refresh_token' not in response.json()
        response = await client.post('/auth/apple', json=body)
        assert response.status_code == 200
        assert login.call_args.kwargs == {}
        response = await client.post('/auth/apple', json={'code': ''})
        assert response.status_code == 422
