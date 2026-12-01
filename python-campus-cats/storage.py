"""PostgreSQL connection and versioned schema for the team campus cat service."""
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

LOCK_CATALOG = 82419010
LOCK_QUEUE = 82419011
LOCK_SCHEMA = 82419012
MIGRATIONS = Path(__file__).resolve().parent / "migrations"


def _row(cursor):
    columns = [column.name for column in cursor.description or ()]

    def make(values):
        return {
            key: value.astimezone(timezone.utc).isoformat(timespec="seconds")
            if isinstance(value, datetime) else value
            for key, value in zip(columns, values)
        }
    return make


class Postgres:
    def __init__(self, dsn):
        import psycopg
        self.conn = psycopg.connect(
            dsn, autocommit=True, row_factory=_row, connect_timeout=4,
            options="-c search_path=public -c timezone=UTC -c lock_timeout=5s",
        )

    def execute(self, query, parameters=()):
        # Only module-owned SQL uses these placeholders. User data stays bound.
        return self.conn.execute(query.replace("?", "%s"), parameters or None)

    def close(self):
        self.conn.close()

    def commit(self):
        self.conn.commit()

    def rollback(self):
        self.conn.rollback()


@contextmanager
def catalog_write(db):
    if isinstance(db, Postgres):
        with db.conn.transaction():
            db.execute("SELECT pg_advisory_xact_lock(?)", (LOCK_CATALOG,))
            yield
    else:
        if not db.in_transaction:
            db.execute("BEGIN IMMEDIATE")
        with db:
            yield


def migrate_postgres(db):
    with db.conn.transaction():
        db.execute("SELECT pg_advisory_xact_lock(?)", (LOCK_SCHEMA,))
        db.execute("CREATE TABLE IF NOT EXISTS campus_cats_schema_migrations (version TEXT PRIMARY KEY)")
        applied = {row["version"] for row in db.execute("SELECT version FROM campus_cats_schema_migrations")}
        files = sorted(MIGRATIONS.glob("*.sql"))
        if not files:
            raise RuntimeError("缺少校园猫 PostgreSQL 迁移文件。")
        if not applied and db.execute(
            "SELECT 1 FROM information_schema.tables WHERE table_schema='public' "
            "AND table_name<>'campus_cats_schema_migrations' LIMIT 1"
        ).fetchone():
            raise RuntimeError("校园猫需要独立数据库，目标库已存在其他表。")
        for file in files:
            if file.name not in applied:
                db.execute(file.read_text(encoding="utf-8"))
                db.execute("INSERT INTO campus_cats_schema_migrations(version) VALUES(?)", (file.name,))
