"""Import approved public cat sightings from a CampusCats database into a fresh atlas."""

import argparse
import json
import sqlite3
from contextlib import closing
from pathlib import Path

from PIL import Image

from catalog import connect
from media import jpeg_bytes, media_name, save_media
from service import MEDIA_NAME, init
from vision import MODEL_VERSION, analyze_crop

BOX = [0, 0, 1, 1]
CAT_FIELDS = ("id", "name", "coat", "breed", "sex", "neutered", "care_status", "temperament", "cover_sighting_id")


def import_atlas(source_file, source_media, target_dir, cat_ids):
    if target_dir.exists():
        raise ValueError("请使用尚不存在的数据目录。")
    with closing(sqlite3.connect(source_file.resolve().as_uri() + "?mode=ro", uri=True)) as source:
        source.row_factory = sqlite3.Row
        manifest = []
        for cat_id in sorted(set(cat_ids)):
            cat = source.execute("SELECT * FROM cats WHERE id=?", (cat_id,)).fetchone()
            if cat is None:
                raise ValueError(f"找不到猫档案 {cat_id}。")
            sightings = source.execute(
                """SELECT s.id, s.crop, f.area, substr(f.observed_at,1,10) AS observed_at
                   FROM sightings s JOIN frames f ON f.id=s.frame_id
                   LEFT JOIN auto_identity a ON a.sighting_id=s.id
                   WHERE s.cat_id=? AND s.status='confirmed' AND a.sighting_id IS NULL
                   ORDER BY s.id""", (cat_id,),
            ).fetchall()
            if not sightings:
                raise ValueError(f"档案 {cat_id} 没有人工审核的已公开照片。")
            for row in sightings:
                if not MEDIA_NAME.fullmatch(row["crop"]):
                    raise ValueError(f"目击 {row['id']} 的裁剪照文件名无效。")
                with Image.open(source_media / row["crop"]) as photo:
                    photo.verify()
            aliases = source.execute(
                "SELECT id, name FROM aliases WHERE cat_id=? AND status='approved'", (cat_id,),
            ).fetchall()
            manifest.append((cat, sightings, aliases))

    init(target_dir)
    with closing(connect(target_dir / "campuscats.db")) as db, db:
        db.execute(
            """INSERT INTO users(id,email,nickname,salt,password_hash,recovery_hash)
               VALUES(1,'migration@example.invalid','图鉴迁移',X'',X'','')"""
        )
        for cat, sightings, aliases in manifest:
            record = dict(cat)
            if record["cover_sighting_id"] not in {row["id"] for row in sightings}:
                record["cover_sighting_id"] = None
            db.execute(
                f"INSERT INTO cats ({','.join(CAT_FIELDS)}) VALUES (?,?,?,?,?,?,?,?,?)",
                tuple(record[field] for field in CAT_FIELDS),
            )
            for row in sightings:
                sighting_id = row["id"]
                with Image.open(source_media / row["crop"]) as source_photo:
                    photo = source_photo.convert("RGB")
                    crop, thumb = jpeg_bytes(photo, 768), jpeg_bytes(photo, 320)
                    analysis = analyze_crop(photo, BOX)
                crop_name, thumb_name = media_name(crop), media_name(thumb)
                save_media(target_dir / "media", {crop_name: crop, thumb_name: thumb})
                db.execute(
                    """INSERT INTO frames (id,user_id,request_id,request_hash,image,area,note,observed_at)
                       VALUES (?,1,?,'',?,?,'',?)""",
                    (sighting_id, f"import-{sighting_id}", f"import-{sighting_id}", row["area"], row["observed_at"]),
                )
                db.execute(
                    """INSERT INTO sightings (id,frame_id,box,crop,analysis,status,cat_id)
                       VALUES (?,?,?,?,?,'confirmed',?)""",
                    (sighting_id, sighting_id, json.dumps(BOX), crop_name, json.dumps(analysis), cat["id"]),
                )
                db.execute("INSERT INTO thumbnails VALUES (?,?)", (sighting_id, thumb_name))
            db.executemany(
                "INSERT INTO aliases (id,cat_id,name,submitter,status) VALUES (?,?,?,1,'approved')",
                [(alias["id"], cat["id"], alias["name"]) for alias in aliases],
            )
    return len(manifest), sum(len(sightings) for _, sightings, _ in manifest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-db", type=Path, required=True)
    parser.add_argument("--source-media", type=Path, required=True)
    parser.add_argument("--target-dir", type=Path, required=True)
    parser.add_argument("--cat-id", type=int, action="append", required=True)
    args = parser.parse_args()
    cats, sightings = import_atlas(args.source_db, args.source_media, args.target_dir, args.cat_id)
    print(f"已导入 {cats} 个档案、{sightings} 条目击，特征版本 {MODEL_VERSION}")
