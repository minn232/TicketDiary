from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

_ENV_FILE = Path(__file__).resolve().parent.parent.parent / ".env"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=str(_ENV_FILE), env_file_encoding='utf-8-sig', extra="ignore")

    DATABASE_URL: str = "postgresql+asyncpg://postgres:password@localhost:5432/ticketdiary"
    SYNC_DATABASE_URL: str = "postgresql://postgres:password@localhost:5432/ticketdiary"
    SECRET_KEY: str
    ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 1440
    REFRESH_TOKEN_EXPIRE_DAYS: int = 30
    KAKAO_REST_API_KEY: str = ""
    KAKAO_REDIRECT_URI: str = ""
    KAKAO_CLIENT_SECRET: str = ""
    # 탈퇴 시 카카오 연결 끊기(unlink)용 앱 어드민 키 - 비어 있으면 unlink를 건너뜀
    KAKAO_ADMIN_KEY: str = ""
    # Sign in with Apple: server only. Never bundle the .p8 or encryption key in the app.
    APPLE_CLIENT_ID: str = "com.TicketDiary.TicketDiary"
    APPLE_TEAM_ID: str = ""
    APPLE_KEY_ID: str = ""
    APPLE_PRIVATE_KEY_PATH: str = ""
    APPLE_TOKEN_ENCRYPTION_KEY: str = ""  # Fernet key, stable across deployments

    KOPIS_API_KEY: str = ""
    KOPIS_BASE_URL: str = "http://www.kopis.or.kr/openApi/restful"
    SETLISTFM_API_KEY: str = ""
    SETLISTFM_BASE_URL: str = "https://api.setlist.fm/rest/1.0"
    LASTFM_API_KEY: str = ""
    LASTFM_BASE_URL: str = "https://ws.audioscrobbler.com/2.0"
    # 예상 셋리 확률 모델(최근성/곡 수 추정/순서, 대표곡 신곡 가중) 사용 여부 - False면 예전
    # 빈도순 top20 + 청취자순 대표곡으로 되돌림
    PRE_SETLIST_MODEL_ENABLED: bool = True
    MUSICBRAINZ_BASE_URL: str = "https://musicbrainz.org/ws/2"
    # MusicBrainz API 이용 정책상 User-Agent에 연락처(이메일 등)가 있어야 함 - 없으면 요청이
    # 차단될 수 있음. 형식: "AppName/Version (contact)"
    MUSICBRAINZ_USER_AGENT: str = "TicketDiary/1.0 (scj7565@gmail.com)"
    # mbid로 확정된 아티스트의 한글 통용명 보강용(wikidata.py). User-Agent는 MUSICBRAINZ_USER_AGENT 재사용
    WIKIDATA_BASE_URL: str = "https://www.wikidata.org"
    GOOGLE_VISION_API_KEY: str = ""
    # 셋리스트 곡 원탭 연결(music_resolve.py) - 셋 다 없으면 해당 서비스는 검색화면으로만 폴백
    SPOTIFY_CLIENT_ID: str = ""
    SPOTIFY_CLIENT_SECRET: str = ""
    YOUTUBE_API_KEY: str = ""
    # LLM_EXTRACT_URL: str = ""  # OCR 파싱이 로컬 regex로 전환되어 현재 미사용
    LLM_EXTRACT_API_KEY: str = ""
    # 아티스트 정규화 관리자 페이지 인증 키 (Nginx Basic Auth와 별개로 앱 레벨에서도 검증)
    ADMIN_API_KEY: str = ""
    LLM_CRAWL_URL: str = ""
    LLM_ARTIST_URL: str = ""
    LLM_DIARY_URL: str = ""
    # LLM팀 블로그 초안 엔드포인트(POST /blog-draft, 콜백 없이 응답으로 바로 돌려줌) - 미설정이면 배치가 건너뜀
    LLM_BLOG_URL: str = ""
    # LLM팀 GPU pod을 매일 켜고 끄기 위한 RunPod REST API 인증 정보 (비용 절감용, 미설정 시 트리거 안 함)
    RUNPOD_API_KEY: str = ""
    RUNPOD_POD_ID: str = ""
    # RUNPOD_POD_ID가 GPU 부족/SSH 실패 등으로 못 뜰 때 순서대로 시도할 보조 pod ID들(쉼표 구분).
    # 같은 RunPod 계정(RUNPOD_API_KEY)·같은 서버 SSH 키·같은 cloudflared 터널이어야 함
    RUNPOD_FALLBACK_POD_IDS: str = ""
    # 매번 새 pod을 만들고 쓴 뒤 삭제하는 방식 - TEMPLATE_ID·NETWORK_VOLUME_ID·GPU_TYPE_IDS(쉼표 구분,
    # 앞이 우선)가 모두 있어야 켜지고, 하나라도 비면 위의 기존 pod stop/resume 방식으로 동작함(되돌리기 스위치).
    # 켜면 POD_ID/FALLBACK은 안 씀. pod은 고정 이름(RUNPOD_POD_NAME)으로 찾아 지움
    RUNPOD_TEMPLATE_ID: str = ""
    RUNPOD_NETWORK_VOLUME_ID: str = ""
    RUNPOD_GPU_TYPE_IDS: str = ""
    RUNPOD_POD_NAME: str = "td-llm-batch"
    # 새 pod의 PUBLIC_KEY에 서버 키(RUNPOD_SSH_KEY_PATH에서 뽑음) 말고 추가로 넣을 공개키들(LLM팀 등, ';' 구분).
    # 템플릿의 PUBLIC_KEY는 콘솔 한 줄 입력이라 줄바꿈이 안 들어가 두 키가 붙어버려서 SSH 인증이 실패함
    # 생성 요청 env로 줄바꿈 구분해 덮어씀
    RUNPOD_EXTRA_PUBLIC_KEYS: str = ""
    # pod을 깨운 뒤 SSH로 접속해서 start_vllm.sh(vLLM+llm_server+cloudflared 기동)를 원격
    # 실행하기 위한 정보. RUNPOD_SSH_KEY_PATH 미설정이면 pod만 켜고 원격 실행은 건너뜀.
    # host/port는 여기 없음 - pod stop/start마다 RunPod이 SSH 외부포트를 바꿔버려서(실측
    # 확인됨) 고정값 대신 매번 RunPod API로 조회함(runpod.py의 _fetch_ssh_endpoint)
    RUNPOD_SSH_USER: str = "root"
    RUNPOD_SSH_KEY_PATH: str = ""
    AWS_ACCESS_KEY_ID: str = ""
    AWS_SECRET_ACCESS_KEY: str = ""
    AWS_REGION: str = "ap-northeast-2"
    S3_BUCKET_NAME: str = "ticketdiary-images"
    FIREBASE_CREDENTIALS_PATH: str = "./firebase-credentials.json"
    APP_ENV: str = "development"
    APP_DEBUG: bool = True
    CORS_ORIGINS: list[str] = ["http://localhost:3000"]


settings = Settings()
