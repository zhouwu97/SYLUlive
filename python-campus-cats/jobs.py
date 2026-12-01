"""Shared admission, leases and recognition results."""
import json
import logging
import time
import uuid
from contextlib import closing

import archive
from media import Problem
from storage import LOCK_QUEUE, Postgres, catalog_write

LIFETIME = "interval '30 minutes'"
LEASE = "interval '120 seconds'"
JOB_COLUMNS = "id,state,result"
FAILED = {"message": "识别未完成，请重新选图提交。"}
SQL_FAILED = json.dumps(FAILED)


def read_job(db, user_id, job_id):
    if job_id == "latest":
        row = db.execute(
            f"SELECT {JOB_COLUMNS} FROM recognition_jobs WHERE user_id=? AND created_at>now()-{LIFETIME} "
            "ORDER BY created_at DESC,id DESC LIMIT 1", (user_id,),
        ).fetchone()
    else:
        row = db.execute(
            f"SELECT {JOB_COLUMNS} FROM recognition_jobs WHERE user_id=? AND id=? AND created_at>now()-{LIFETIME}",
            (user_id, job_id),
        ).fetchone()
    if not row:
        raise Problem("这次识别已过期或不存在。", 404)
    if row["result"] is None:
        del row["result"]
    return row


def admit(db, user_id, job_id, photo):
    with db.conn.transaction():
        db.execute("SELECT pg_advisory_xact_lock(?)", (LOCK_QUEUE,))
        existing = db.execute(
            f"SELECT {JOB_COLUMNS} FROM recognition_jobs WHERE user_id=? AND id=? AND created_at>now()-{LIFETIME}",
            (user_id, job_id),
        ).fetchone()
        if existing:
            if existing["result"] is None:
                del existing["result"]
            return existing
        if not photo:
            raise Problem("无法完整读取照片，请重新提交。")
        if db.execute(
            f"SELECT count(*) AS total FROM recognition_jobs WHERE user_id=? AND created_at>now()-{LIFETIME}",
            (user_id,),
        ).fetchone()["total"] >= 6:
            raise Problem("近期识别次数已达上限，请稍后重试。", 429)
        if db.execute(
            f"SELECT count(*) AS total FROM recognition_jobs WHERE state='queued' AND created_at>now()-{LIFETIME}",
        ).fetchone()["total"] >= 4:
            raise Problem("识别繁忙，请稍后重试。", 503)
        archive.ensure_user(db, user_id)
        db.execute(
            f"DELETE FROM recognition_jobs WHERE user_id=? AND id=? AND created_at<=now()-{LIFETIME}",
            (user_id, job_id),
        )
        db.execute(
            "INSERT INTO recognition_jobs(user_id,id,state,photo) VALUES(?,?,'queued',?)",
            (user_id, job_id, photo),
        )
        return {"id": job_id, "state": "queued"}


def claim(db):
    with db.conn.transaction():
        db.execute("SELECT pg_advisory_xact_lock(?)", (LOCK_QUEUE,))
        db.execute(f"DELETE FROM recognition_jobs WHERE created_at<=now()-{LIFETIME}")
        db.execute(
            "UPDATE recognition_jobs SET state='failed', photo=NULL, lease_until=NULL, lease_token=NULL, result=?::jsonb "
            "WHERE state='running' AND lease_until<=clock_timestamp()", (SQL_FAILED,),
        )
        if db.execute("SELECT 1 FROM recognition_jobs WHERE state='running' LIMIT 1").fetchone():
            return None
        job = db.execute(
            "SELECT user_id,id,photo FROM recognition_jobs WHERE state='queued' ORDER BY created_at,id LIMIT 1",
        ).fetchone()
        if job is None:
            return None
        token = uuid.uuid4()
        db.execute(
            f"UPDATE recognition_jobs SET state='running',lease_until=clock_timestamp()+{LEASE},lease_token=? WHERE user_id=? AND id=?",
            (token, job["user_id"], job["id"]),
        )
        return dict(job, lease_token=token)


def finish(db, job, result, state, media_dir, body=None, prepared=None):
    with catalog_write(db):
        row = db.execute(
            f"SELECT 1 FROM recognition_jobs WHERE user_id=? AND id=? AND lease_token=? "
            f"AND lease_until>clock_timestamp() AND created_at>clock_timestamp()-{LIFETIME} FOR UPDATE",
            (job["user_id"], job["id"], job["lease_token"]),
        ).fetchone()
        if not row:
            return False
        if prepared is not None:
            result["archive"] = archive.persist_prepared(
                db, media_dir, job["user_id"], body, prepared, job["id"],
            )
        db.execute(
            "UPDATE recognition_jobs SET state=?,photo=NULL,lease_until=NULL,lease_token=NULL,result=?::jsonb "
            "WHERE user_id=? AND id=?",
            (state, json.dumps(result, ensure_ascii=False), job["user_id"], job["id"]),
        )
        return True


def process(db, job, media_dir, recognize):
    try:
        body = json.loads(job["photo"])
    except (ValueError, UnicodeError):
        return finish(db, job, {"message": "无法读取请求数据。"}, "failed", media_dir)
    try:
        result = recognize(db, media_dir, body)
        prepared = archive.prepare_archive(body, result)
    except Problem as error:
        if error.status >= 500:
            logging.warning("campus_cats recognition issue job=%s status=%s", job["id"], error.status)
        return finish(db, job, {"message": error.public_message}, "failed", media_dir)
    except Exception as error:
        logging.error("campus_cats recognition failed job=%s error_type=%s", job["id"], type(error).__name__)
        return finish(db, job, FAILED, "failed", media_dir)
    try:
        return finish(db, job, result, "done", media_dir, body, prepared)
    except Exception as error:
        logging.error("campus_cats archive failed job=%s error_type=%s", job["id"], type(error).__name__)
        result["archive"] = {"state": "error", "message": "档案暂未写入，请稍后重试。"}
        return finish(db, job, result, "done", media_dir)


def worker(dsn, media_dir, recognize):
    last_settlement = 0.0
    while True:
        try:
            with closing(Postgres(dsn)) as db:
                if time.monotonic() - last_settlement >= 30:
                    with catalog_write(db):
                        archive.finalize_due(db)
                    last_settlement = time.monotonic()
                job = claim(db)
                if job is not None:
                    started = time.monotonic()
                    committed = process(db, job, media_dir, recognize)
                    logging.info("campus_cats job=%s committed=%s duration_ms=%d", job["id"],
                                 committed, int((time.monotonic() - started) * 1000))
                    continue
        except Exception as error:
            logging.error("campus_cats worker unavailable error_type=%s", type(error).__name__)
        time.sleep(1)
