
"""Move the integrated campus cats SQLite catalogue into an empty dedicated PostgreSQL database."""
import argparse
import hashlib
import json
import os
import sqlite3
from contextlib import closing
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from media import save_media
from service import MEDIA_NAME
from storage import LOCK_QUEUE, Postgres, catalog_write, migrate_postgres

# Authentication tables and temporary recognition state do not belong to the new catalogue.
TABLES = {
    "campus_areas": "name sort_order",
    "cats": "id name coat breed evidence sex neutered care_status temperament cover_sighting_id",
    "frames": "id user_id request_id request_hash image area note observed_at latitude longitude location_accuracy",
    "sightings": "id frame_id box crop analysis status suggested_cat_id cat_id",
    "spot_checks": "id user_id request_id area started state peak",
    "thumbnails": "sighting_id image",
    "auto_identity": "sighting_id first_reference second_reference",
    "aliases": "id cat_id name submitter status",
    "audit": "id actor kind target before_state after_state reason created_at",
    "ballots": "id sighting_id status expires_at created_at closed_at winner_option_id resolution",
    "ballot_options": "id ballot_id cat_id name probability",
    "ballot_votes": "ballot_id user_id option_id created_at",
}
ACTOR_FIELDS = {"user_id", "actor", "submitter"}
TIMESTAMP_FIELDS = {"observed_at", "created_at", "closed_at"}


def import_sqlite(source_db, source_media, target_media, dsn, source_timezone):
    if source_media.resolve() == target_media.resolve():
        raise ValueError("源媒体和目标媒体必须是不同目录。")
    zone = ZoneInfo(source_timezone)
    digest = hashlib.sha256()
    with closing(sqlite3.connect(source_db.resolve().as_uri() + "?mode=ro", uri=True)) as source:
        source.row_factory = sqlite3.Row
        source.execute("BEGIN")
        if source.execute("PRAGMA foreign_key_check").fetchone():
            raise ValueError("SQLite 有无效关联，请先修复备份。")
        users = {}
        for row in source.execute("SELECT id,email FROM users"):
            uid = row["id"]
            if uid < 0:
                raise ValueError("源库账号标识不能为负数。")
            users[uid] = uid if uid == 0 or row["email"] == f"campus-user-{uid}@internal.invalid" else -uid
        rows = {}
        media_names = set()
        for table, fields in TABLES.items():
            columns = fields.split()
            rows[table] = []
            for raw in source.execute(f"SELECT {','.join(columns)} FROM {table} ORDER BY {','.join(columns)}"):
                record = dict(raw)
                for column, value in record.items():
                    if column in ACTOR_FIELDS:
                        record[column] = users[value]
                    if column in TIMESTAMP_FIELDS and value:
                        date = datetime.fromisoformat(value)
                        record[column] = (date if date.tzinfo else date.replace(tzinfo=zone)).isoformat()
                if table == "sightings":
                    media_names.add(record["crop"])
                    json.loads(record["analysis"])
                if table == "thumbnails":
                    media_names.add(record["image"])
                if table == "frames":
                    if MEDIA_NAME.fullmatch(record["image"]):
                        media_names.add(record["image"])
                    elif record["image"] != f"import-{record['id']}":
                        raise ValueError("源库存在无法定位原图的帧。")
                digest.update(json.dumps([table, record], ensure_ascii=False).encode())
                rows[table].append(record)
    count = {table: len(entries) for table, entries in rows.items()}
    actors = sorted({record[key] for entries in rows.values() for record in entries for key in record if key in ACTOR_FIELDS})
    count["actors"] = len(actors)
    digest = digest.hexdigest()
    with closing(Postgres(dsn)) as db:
        migrate_postgres(db)
        with catalog_write(db):
            db.execute("SELECT pg_advisory_xact_lock(?)", (LOCK_QUEUE,))
            if db.execute("SELECT 1 FROM legacy_import WHERE source_digest=?", (digest,)).fetchone():
                return count, False
            if db.execute("SELECT 1 FROM legacy_import UNION ALL SELECT 1 FROM recognition_jobs LIMIT 1").fetchone():
                raise ValueError("目标库已使用，请提供空的校园猫专用数据库。")
            if db.execute("SELECT 1 FROM actors").fetchone() or any(
                db.execute(f"SELECT 1 FROM {table} LIMIT 1").fetchone() for table in TABLES
            ):
                raise ValueError("目标库已存在业务记录。")
            for name in sorted(media_names):
                if not MEDIA_NAME.fullmatch(name) or not (source_media / name).is_file():
                    raise ValueError(f"媒体引用不存在或格式无效：{name}")
            target_media.mkdir(parents=True, exist_ok=True)
            for name in sorted(media_names):
                content = (source_media / name).read_bytes()
                if hashlib.sha256(content).hexdigest() + ".jpg" != name:
                    raise ValueError(f"源媒体内容与索引不符：{name}")
                if (target_media / name).exists() and (target_media / name).read_bytes() != content:
                    raise ValueError(f"目标媒体内容冲突：{name}")
                save_media(target_media, {name: content})
            for uid in actors:
                db.execute("INSERT INTO actors(id) VALUES(?)", (uid,))
            for table, entries in rows.items():
                fields = TABLES[table].split()
                placeholders = ",".join("?" for _ in fields)
                for record in entries:
                    db.execute(f"INSERT INTO {table} ({','.join(fields)}) VALUES({placeholders})",
                               tuple(None if field == "cover_sighting_id" else record[field] for field in fields))
                if db.execute(f"SELECT count(*) AS total FROM {table}").fetchone()["total"] != len(entries):
                    raise RuntimeError(f"{table} 记录数量不一致")
                if "id" in fields and any(record["id"] > 0 for record in entries):
                    db.execute(f"SELECT setval(pg_get_serial_sequence(?, 'id'), (SELECT MAX(id) FROM {table}))",
                               (table,))
            for cat in rows["cats"]:
                if cat["cover_sighting_id"] is not None:
                    db.execute("UPDATE cats SET cover_sighting_id=? WHERE id=?",
                               (cat["cover_sighting_id"], cat["id"]))
            db.execute("INSERT INTO legacy_import(source_digest,counts) VALUES(?,?::jsonb)",
                       (digest, json.dumps(count)))
    return count, True


def prune_orphans(dsn, media_dir, apply):
    with closing(Postgres(dsn)) as db, catalog_write(db):
        db.execute("SELECT 1 FROM campus_cats_schema_migrations").fetchone()
        referenced = {r["name"] for r in db.execute(
            "SELECT image AS name FROM frames UNION SELECT crop FROM sightings UNION SELECT image FROM thumbnails"
        )}
        orphans = sorted(p for p in media_dir.iterdir() if p.is_file()
                         and MEDIA_NAME.fullmatch(p.name) and p.name not in referenced)
        if apply:
            for path in orphans:
                path.unlink()
        return len(orphans)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    migrate = commands.add_parser("import")
    migrate.add_argument("--source-db", type=Path, required=True)
    migrate.add_argument("--source-media", type=Path, required=True)
    migrate.add_argument("--target-media", type=Path, required=True)
    migrate.add_argument("--source-timezone", required=True)
    clean = commands.add_parser("prune")
    clean.add_argument("--target-media", type=Path, required=True)
    clean.add_argument("--apply", action="store_true")
    commands.add_parser("schema")
    args = parser.parse_args()
    dsn = os.environ["CAMPUS_CATS_DATABASE_URL"]
    if args.command == "schema":
        with closing(Postgres(dsn)) as db:
            migrate_postgres(db)
        return
    if args.command == "prune":
        print(json.dumps({"orphans": prune_orphans(dsn, args.target_media, args.apply), "applied": args.apply}))
        return
    counts, imported = import_sqlite(args.source_db, args.source_media, args.target_media, dsn, args.source_timezone)
    print(json.dumps({"imported": imported, "counts": counts}, ensure_ascii=False))


if __name__ == "__main__":
    main()
