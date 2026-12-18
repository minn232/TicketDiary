import uuid
import enum

from sqlalchemy import Column, String, Boolean, DateTime, Enum as SAEnum, text
from sqlalchemy.dialects.postgresql import UUID, JSONB
from sqlalchemy.orm import relationship

from app.core.database import Base


# 유저 로그인 방식 (카카오 / Apple / 게스트)
class UserRole(str, enum.Enum):
    KAKAO_USER = "kakao_user"
    APPLE_USER = "apple_user"
    GUEST = "guest"


# 유저 계정 (role로 로그인 방식 구분)
class User(Base):
    __tablename__ = "users"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    kakao_id = Column(String, unique=True, nullable=True, index=True)
    apple_id = Column(String, unique=True, nullable=True, index=True)
    apple_refresh_token = Column(String, nullable=True)  # encrypted at rest
    apple_verified_at = Column(DateTime(timezone=True), nullable=True)
    apple_revoked = Column(Boolean, nullable=False, server_default=text("false"), default=False)
    guest_token = Column(String, unique=True, nullable=True, index=True)
    nickname = Column(String, nullable=True)
    profile_image_url = Column(String, nullable=True)
    role = Column(SAEnum(UserRole, values_callable=lambda x: [e.value for e in x]), default=UserRole.KAKAO_USER)
    fcm_token = Column(String, nullable=True)
    show_predicted_setlist = Column(Boolean, nullable=False, server_default=text("true"))
    # 연결 카드에서 상대에게 내 다음 공연(내 단독 기록)을 보여줄지 - 겹치는 기록은 이 값과 무관하게 보임
    share_next_concert = Column(Boolean, nullable=False, server_default=text("true"))
    notification_settings = Column(
        JSONB,
        nullable=False,
        server_default=text(
            '\'{"delivery": true, "day_before": true, "concert_day": true, '
            '"ticketing": true, "new_concert": true, "blog_draft": true}\'::jsonb'
        ),
        default=lambda: {
            "delivery": True,
            "day_before": True,
            "concert_day": True,
            "ticketing": True,
            "new_concert": True,
            "blog_draft": True,
        },
    )
    tickets = relationship("Ticket", backref="user", cascade="all, delete-orphan")
    artist_follow = relationship("ArtistFollow", backref="user", uselist=False, cascade="all, delete")
    concert_follow = relationship("ConcertFollow", backref="user", uselist=False, cascade="all, delete")
    news_feeds = relationship("NewsFeed", cascade="all, delete-orphan")
