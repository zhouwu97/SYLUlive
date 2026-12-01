"""Automatic archive decisions and 24-hour community ballots."""

import json
import re
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from catalog import audit, iso
from media import Problem, prepare, save_media
from storage import Postgres, catalog_write

ATTACH_THRESHOLD = 0.70
CREATE_THRESHOLD = 0.80
BALLOT_TTL_SECONDS = 24 * 3600
OPTION_LIMIT = 3
SYSTEM_USER = 0
MEDIA_FILENAME = re.compile(r"[0-9a-f]{64}\.jpg")


def ballot_time(db):
    if isinstance(db, Postgres):
        return db.execute("SELECT floor(extract(epoch FROM clock_timestamp()))::bigint AS epoch").fetchone()["epoch"]
    return int(time.time())


def ensure_user(db, user_id):
    """Keep archived sightings attachable even when the gateway user never logged in here."""
    if type(user_id) is not int or user_id < 0:
        raise Problem("用户标识无效。")
    if isinstance(db, Postgres):
        db.execute("INSERT INTO actors(id) VALUES(?) ON CONFLICT DO NOTHING", (user_id,))
        return
    db.execute(
        "INSERT OR IGNORE INTO users(id,email,nickname,salt,password_hash,recovery_hash,role) "
        "VALUES(?,?,?,?,?,?,?)",
        (user_id, f"campus-user-{user_id}@internal.invalid", f"校园用户 {user_id}", b"", b"", "", "member"),
    )


def _similarity(value):
    try:
        score = float(value)
    except (TypeError, ValueError):
        return 0.0
    return max(0.0, min(1.0, score))


def _best_candidates(raw):
    best = {}
    for item in raw or ():
        if not isinstance(item, dict):
            continue
        cat_id = item.get("id")
        if type(cat_id) is not int or cat_id <= 0:
            continue
        score = _similarity(item.get("similarity"))
        if cat_id not in best or score > best[cat_id]["similarity"]:
            best[cat_id] = {
                "cat_id": cat_id,
                "name": str(item.get("name") or ""),
                "similarity": score,
            }
    ordered = sorted(best.values(), key=lambda item: (-item["similarity"], item["cat_id"]))
    return ordered[:OPTION_LIMIT]


def options_for(candidates):
    """Turn ranked visual similarities into attach/new probabilities."""
    ranked = _best_candidates(candidates)
    options = [
        {
            "cat_id": item["cat_id"],
            "name": item["name"],
            "probability": round(item["similarity"], 4),
        }
        for item in ranked
    ]
    new_probability = round(1.0 - ranked[0]["similarity"], 4) if ranked else 1.0
    options.append({"cat_id": None, "name": "", "probability": max(0.0, new_probability)})
    return options


def decide(candidates):
    options = options_for(candidates)
    best = max(options, key=lambda item: (item["probability"], item["cat_id"] is not None))
    probability = best["probability"]
    if best["cat_id"] is not None and probability >= ATTACH_THRESHOLD:
        return {"decision": "attach", "cat_id": best["cat_id"], "probability": probability, "options": options}
    if best["cat_id"] is None and probability >= CREATE_THRESHOLD:
        return {"decision": "new", "cat_id": None, "probability": probability, "options": options}
    return {"decision": "ballot", "cat_id": None, "probability": probability, "options": options}


def create_cat(db, analysis):
    coat = str((analysis or {}).get("coat_hint") or "")[:80]
    cursor = db.execute(
        "INSERT INTO cats(name,coat,evidence) VALUES(?,?,?) RETURNING id",
        ("校园猫", coat, "拍照识猫自动建档，待补充资料"),
    )
    cat_id = cursor.fetchone()["id"]
    db.execute("UPDATE cats SET name=? WHERE id=?", (f"校园猫 #{cat_id}", cat_id))
    return cat_id


def _option_rows(db, ballot_id):
    return db.execute(
        "SELECT o.id,o.cat_id,o.name,o.probability,COUNT(v.user_id) AS votes "
        "FROM ballot_options o LEFT JOIN ballot_votes v ON v.option_id=o.id "
        "WHERE o.ballot_id=? GROUP BY o.id ORDER BY o.id",
        (ballot_id,),
    ).fetchall()


def _winner(rows):
    if not rows:
        raise Problem("投票选项缺失。", 500)
    return max(rows, key=lambda row: (row["votes"], row["probability"], -row["id"]))


def _apply_winner(db, ballot_id, option):
    ballot = db.execute("SELECT sighting_id FROM ballots WHERE id=?", (ballot_id,)).fetchone()
    if ballot is None:
        raise Problem("投票不存在。", 404)
    sighting = db.execute("SELECT status,cat_id FROM sightings WHERE id=?", (ballot["sighting_id"],)).fetchone()
    if sighting is None or sighting["status"] != "pending":
        db.execute("UPDATE ballots SET status='closed', closed_at=?, resolution='reviewed' WHERE id=?",
                   (iso(), ballot_id))
        return
    cat_id = option["cat_id"]
    if cat_id is not None and db.execute(
        "SELECT 1 FROM sightings s JOIN sightings target ON target.frame_id=s.frame_id "
        "WHERE target.id=? AND s.cat_id=?", (ballot["sighting_id"], cat_id),
    ).fetchone():
        db.execute("UPDATE ballots SET status='closed', closed_at=?, resolution='frame_conflict' WHERE id=?",
                   (iso(), ballot_id))
        return
    if cat_id is None:
        cat_id = create_cat(db, {})
    db.execute("UPDATE sightings SET status='confirmed',cat_id=? WHERE id=?", (cat_id, ballot["sighting_id"]))
    audit(
        db, SYSTEM_USER, "identity_ballot", ballot["sighting_id"],
        ["pending", None], ["confirmed", cat_id], "24 小时投票截止，按票数最多执行",
    )
    db.execute(
        "UPDATE ballots SET status='closed',closed_at=?,winner_option_id=? WHERE id=?",
        (iso(), option["id"], ballot_id),
    )


def _finalize_if_due(db, ballot_id):
    row = db.execute("SELECT expires_at FROM ballots WHERE id=? AND status='open'", (ballot_id,)).fetchone()
    if row is None or row["expires_at"] > ballot_time(db):
        return
    _apply_winner(db, ballot_id, _winner(_option_rows(db, ballot_id)))


def finalize_due(db):
    rows = db.execute(
        "SELECT id FROM ballots WHERE status='open' AND expires_at<=? ORDER BY id",
        (ballot_time(db),),
    ).fetchall()
    if rows:
        ensure_user(db, SYSTEM_USER)
    for row in rows:
        _finalize_if_due(db, row["id"])


def persist(db, media_dir, user_id, body, result, request_id=None):
    prepared = prepare_archive(body, result)
    with catalog_write(db):
        return persist_prepared(db, media_dir, user_id, body, prepared, request_id)


def prepare_archive(body, result):
    cats = [item for item in (result.get("cats") or ()) if isinstance(item, dict) and item.get("box")]
    if not cats:
        return None
    boxes = [item["box"] for item in cats]
    return cats, prepare(body.get("photo"), boxes)


def persist_prepared(db, media_dir, user_id, body, prepared, request_id=None):
    if prepared is None:
        return {"state": "no_cat", "items": []}
    cats, (frame_name, targets, media) = prepared
    request_id = request_id or f"auto-{frame_name[:40]}"
    existing = db.execute(
        "SELECT id FROM frames WHERE user_id=? AND request_id=?", (user_id, request_id),
    ).fetchone()
    if existing:
        return {"state": "duplicate", "frame_id": existing["id"], "items": []}
    if db.execute("SELECT 1 FROM frames WHERE image=?", (frame_name,)).fetchone():
        return {"state": "duplicate", "items": []}

    area = str(body.get("area") or "").strip()[:80] or "校园"
    note = str(body.get("note") or "").strip()[:800]
    ensure_user(db, user_id)
    frame_id = db.execute(
        "INSERT INTO frames(user_id,request_id,request_hash,image,area,note,observed_at) VALUES(?,?,?,?,?,?,?) RETURNING id",
        (user_id, request_id, frame_name, frame_name, area, note, iso()),
    ).fetchone()["id"]
    items = []
    used_cats = set()
    for cat, target in zip(cats, targets):
        box, crop, thumb, analysis, _ = target
        proposal = decide(cat.get("candidates"))
        cursor = db.execute(
            "INSERT INTO sightings(frame_id,box,crop,analysis) VALUES(?,?,?,?) RETURNING id",
            (frame_id, json.dumps(box), crop, json.dumps(analysis)),
        )
        sighting_id = cursor.fetchone()["id"]
        db.execute("INSERT INTO thumbnails(sighting_id,image) VALUES(?,?)", (sighting_id, thumb))
        outcome = {"sighting_id": sighting_id, "decision": proposal["decision"],
                   "probability": proposal["probability"], "cat_id": None, "cat_name": "", "ballot_id": None}
        if proposal["decision"] == "attach":
            cat_id = proposal["cat_id"]
            row = db.execute("SELECT name FROM cats WHERE id=?", (cat_id,)).fetchone()
            if row is None or cat_id in used_cats:
                proposal["decision"] = "new"
            else:
                used_cats.add(cat_id)
                db.execute("UPDATE sightings SET status='confirmed',cat_id=? WHERE id=?", (cat_id, sighting_id))
                audit(db, user_id, "identity_auto_model", sighting_id, ["pending", None],
                      ["confirmed", cat_id], f"外观相似度 {proposal['probability']:.2f} 达到自动归属阈值")
                outcome.update(decision="attach", cat_id=cat_id, cat_name=row["name"])
        if proposal["decision"] == "new":
            cat_id = create_cat(db, cat)
            db.execute("UPDATE sightings SET status='confirmed',cat_id=? WHERE id=?", (cat_id, sighting_id))
            audit(db, user_id, "identity_auto_model", sighting_id, ["pending", None],
                  ["confirmed", cat_id], "无足够相似的已有档案，自动新建档案")
            outcome.update(decision="new", cat_id=cat_id, cat_name=f"校园猫 #{cat_id}")
        if proposal["decision"] == "ballot":
            expires = ballot_time(db) + BALLOT_TTL_SECONDS
            ballot_id = db.execute(
                "INSERT INTO ballots(sighting_id,expires_at,created_at) VALUES(?,?,?) RETURNING id",
                (sighting_id, expires, iso()),
            ).fetchone()["id"]
            for option in proposal["options"]:
                db.execute(
                    "INSERT INTO ballot_options(ballot_id,cat_id,name,probability) VALUES(?,?,?,?)",
                    (ballot_id, option["cat_id"], option["name"], option["probability"]),
                )
            audit(db, user_id, "identity_ballot", sighting_id, ["pending", None],
                  ["ballot", ballot_id], "自动判定置信度不足，已发布 24 小时用户投票")
            outcome.update(
                decision="ballot",
                ballot_id=ballot_id,
                expires_at=datetime.fromtimestamp(expires, timezone.utc).isoformat(timespec="seconds"),
            )
        items.append(outcome)
    # Do not unlink on rollback: another frame can share a crop. Offline GC checks all references.
    save_media(media_dir, media)
    return {"state": "archived", "frame_id": frame_id, "items": items}


def list_ballots(db, user_id, *, finalize=True):
    if finalize:
        finalize_due(db)
    rows = db.execute(
        "SELECT b.id,b.sighting_id,b.expires_at,f.area,f.observed_at,s.crop "
        "FROM ballots b JOIN sightings s ON s.id=b.sighting_id JOIN frames f ON f.id=s.frame_id "
        "WHERE b.status='open' AND b.expires_at>? ORDER BY b.expires_at, b.id",
        (ballot_time(db),),
    ).fetchall()
    ballots = []
    for row in rows:
        options = _option_rows(db, row["id"])
        mine = db.execute(
            "SELECT option_id FROM ballot_votes WHERE ballot_id=? AND user_id=?",
            (row["id"], user_id),
        ).fetchone()
        ballots.append({
            "id": row["id"],
            "sighting_id": row["sighting_id"],
            "area": row["area"],
            "observed_at": row["observed_at"],
            "expires_at": datetime.fromtimestamp(row["expires_at"], timezone.utc).isoformat(timespec="seconds"),
            "my_vote": mine["option_id"] if mine else None,
            "options": [
                {"id": option["id"], "cat_id": option["cat_id"], "name": option["name"],
                 "probability": option["probability"], "votes": option["votes"]}
                for option in options
            ],
        })
    return {"ballots": ballots}


def vote(db, user_id, ballot_id, option_id):
    ensure_user(db, user_id)
    ballot = db.execute("SELECT status,expires_at FROM ballots WHERE id=?", (ballot_id,)).fetchone()
    if ballot is None:
        raise Problem("这条投票不存在或已结束。", 404)
    if ballot["status"] != "open" or ballot["expires_at"] <= ballot_time(db):
        raise Problem("投票已截止。", 409)
    option = db.execute(
        "SELECT id FROM ballot_options WHERE id=? AND ballot_id=?", (option_id, ballot_id),
    ).fetchone()
    if option is None:
        raise Problem("投票选项无效。", 400)
    db.execute(
        "INSERT INTO ballot_votes(ballot_id,user_id,option_id,created_at) VALUES(?,?,?,?) "
        "ON CONFLICT(ballot_id,user_id) DO UPDATE SET option_id=excluded.option_id,created_at=excluded.created_at",
        (ballot_id, user_id, option_id, iso()),
    )
    states = list_ballots(db, user_id, finalize=False)["ballots"]
    current = next((item for item in states if item["id"] == ballot_id), None)
    return {"ballot": current, "closed": current is None}


def ballot_photo(db, media_dir, ballot_id):
    row = db.execute(
        "SELECT s.crop FROM ballots b JOIN sightings s ON s.id=b.sighting_id "
        "WHERE b.id=? AND b.status='open' AND b.expires_at>? AND s.status='pending'",
        (ballot_id, ballot_time(db)),
    ).fetchone()
    if row is None:
        raise Problem("这条投票不存在。", 404)
    name = row["crop"]
    if not MEDIA_FILENAME.fullmatch(name):
        raise Problem("投票照片不存在。", 404)
    try:
        return (Path(media_dir) / name).read_bytes()
    except FileNotFoundError:
        raise Problem("投票照片不存在。", 404) from None
