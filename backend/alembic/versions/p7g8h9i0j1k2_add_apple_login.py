"""Add Apple accounts and encrypted revocation credentials."""
from alembic import op
import sqlalchemy as sa

revision = "p7g8h9i0j1k2"
down_revision = "o6f7g8h9i0j1"
branch_labels = None
depends_on = None


def upgrade():
    # Enum values must be committed before PostgreSQL allows them to be used.
    with op.get_context().autocommit_block():
        op.execute("ALTER TYPE userrole ADD VALUE IF NOT EXISTS 'apple_user'")
    op.add_column("users", sa.Column("apple_id", sa.String(), nullable=True))
    op.create_index("ix_users_apple_id", "users", ["apple_id"], unique=True)
    op.add_column("users", sa.Column("apple_refresh_token", sa.String(), nullable=True))
    op.add_column("users", sa.Column("apple_verified_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("users", sa.Column("apple_revoked", sa.Boolean(), nullable=False, server_default=sa.text("false")))


def downgrade():
    # Refuse to orphan Apple accounts or lose their revocation credentials.
    op.execute("""DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM users WHERE role = 'apple_user') THEN
            RAISE EXCEPTION 'Delete or migrate Apple accounts before downgrading';
        END IF;
    END $$;""")
    op.drop_column("users", "apple_revoked")
    op.drop_column("users", "apple_verified_at")
    op.drop_column("users", "apple_refresh_token")
    op.drop_index("ix_users_apple_id", table_name="users")
    op.drop_column("users", "apple_id")
    # PostgreSQL cannot drop an individual enum label; unused apple_user is retained.
