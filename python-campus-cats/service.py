"""Team-owned atlas and internal photo inference endpoints."""

import hmac
import json
import logging
import os
import re
import time
import threading
from contextlib import closing
from pathlib import Path
from wsgiref.simple_server import make_server
from http import HTTPStatus

import ai_vision
import archive
import detector
import jobs
import clip_classifier
from catalog import catalog, connect, identify, migrate, review_identity, stats
from storage import Postgres, catalog_write, migrate_postgres
from media import Problem, canonical_photo

ROOT = Path(__file__).resolve().parent
MEDIA = re.compile(r"/media/(crop|thumb)/(\d{1,18})\.jpg")
BALLOT = re.compile(r"/internal/ballots/(\d{1,18})/(vote|photo)")
RECOGNITION = re.compile(r"/internal/recognitions/(latest|cats-[0-9a-f]{32})")
REVIEW = re.compile(r"/internal/reviews/([0-9]{1,18})(/photo)?")
DETAIL = re.compile(r"/api/cats/(\d{1,18})")
MEDIA_NAME = re.compile(r"[0-9a-f]{64}\.jpg")
MAX_REQUEST = 9 * 1024 * 1024
MAX_BALLOT_BODY = 4096


def recognition_budget():
    try:
        return max(10.0, min(95.0, float(os.environ.get("CAMPUSCATS_RECOGNITION_BUDGET", "80"))))
    except ValueError:
        return 80.0


def init(data_dir, dsn=None):
    data_dir.mkdir(parents=True, exist_ok=True)
    (data_dir / "media").mkdir(exist_ok=True)
    if dsn:
        with closing(Postgres(dsn)) as db:
            migrate_postgres(db)
        return
    with closing(connect(data_dir / "campuscats.db")) as db, db:
        db.executescript((ROOT / "schema.sql").read_text(encoding="utf-8"))
        migrate(db)


def public_detail(db, cat_id):
    cat = catalog(db).get(cat_id)
    if cat is None:
        raise Problem("档案不存在或已撤回。", 404)
    day = "(f.observed_at AT TIME ZONE 'Asia/Shanghai')::date::text" if isinstance(db, Postgres) else "substr(f.observed_at,1,10)"
    rows = db.execute(
        f"""SELECT s.id, s.cat_id, f.area, {day} AS observed_at
           FROM sightings s JOIN frames f ON f.id=s.frame_id
           WHERE s.cat_id=? AND s.status='confirmed'
           ORDER BY f.observed_at DESC, s.id DESC""", (cat_id,),
    )
    sightings = [
        dict(row, status="confirmed", cat_name=cat["name"],
             photo_url=f"/media/crop/{row['id']}.jpg")
        for row in rows
    ]
    return {"cat": cat, "sightings": sightings}


def public_media(db, folder, kind, sighting_id):
    row = db.execute(
        """SELECT s.crop, t.image AS thumb FROM sightings s
           LEFT JOIN thumbnails t ON s.id=t.sighting_id
           WHERE s.id=? AND s.status='confirmed'""", (sighting_id,),
    ).fetchone()
    if row:
        name = (row["thumb"] or row["crop"]) if kind == "thumb" else row["crop"]
        if MEDIA_NAME.fullmatch(name):
            try:
                return (folder / name).read_bytes()
            except FileNotFoundError:
                pass
    raise Problem("照片不存在或已撤回。", 404)


def recognition_result(db, folder, payload):
    if not isinstance(payload, dict) or payload.get("cloud_photo") is not True:
        raise Problem("请先同意将本次照片用于识别。")
    cloud = ai_vision.has_cloud_vlm()
    body = {"photo": payload.get("photo"), "box_mode": "auto", "cloud_photo": cloud}
    _, image = canonical_photo(body["photo"])
    channel_span = max(high - low for low, high in image.getextrema())
    if channel_span == 0:
        return {"cloud_enabled": cloud, "cloud_status": "not_needed", "scene_status": "no_cat",
                "scene_reason": "uniform_image", "cats": []}
    # Lossy encoders can introduce small channel variations in a solid swatch.
    if channel_span <= 8:
        return {"cloud_enabled": cloud, "cloud_status": "not_needed", "scene_status": "unconfirmed",
                "scene_reason": "low_contrast", "cats": []}
    has_detector = detector.is_enabled() or clip_classifier.is_enabled()
    if not cloud and not has_detector:
        return {"cloud_enabled": False, "cloud_status": "disabled", "scene_status": "unavailable", "cats": []}
    deadline = time.monotonic() + recognition_budget()
    result = identify(db, body, media_dir=folder, image=image, deadline=deadline) if has_detector else {"results": []}
    scene_uncertain = False
    scene_review = cloud and not any(not item.get("not_cat") for item in result["results"])
    if scene_review:
        try:
            result = identify(db, dict(body, box_mode="cloud_review"), media_dir=folder, image=image, deadline=deadline)
        except Problem as error:
            if error.status not in (422, 503):
                raise
            scene_uncertain = True
    cats = []
    reviewed = 0
    for item in result["results"]:
        if item.get("not_cat"):
            continue
        compare = item.get("vlm_compare") or {}
        profile = item.get("ai_profile") or {}
        identity = item.get("record_status") or {}
        species_confirmed = any(
            response.get("source") == "vlm" and response.get("is_cat") is True
            for response in (compare, profile)
        )
        if scene_review and not species_confirmed:
            scene_uncertain = True
            continue
        if species_confirmed:
            reviewed += 1
        confirmed = (
            cloud and compare.get("source") == "vlm" and compare.get("is_cat") is True
            and compare.get("verdict") == "same_cat"
            and identity.get("status") == "possible_match" and identity.get("top_cat_id")
        )
        cats.append({
            "box": item["box"],
            "status": "possible_match" if confirmed else "unconfirmed",
            "cat_id": identity.get("top_cat_id") if confirmed else None,
            "cat_name": identity.get("top_cat_name") if confirmed else None,
            "breed_hint": profile.get("breed") if profile.get("source") == "vlm" else None,
            "candidates": [
                {key: candidate.get(key) for key in ("id", "name", "photo_url", "thumbnail_url", "similarity")}
                for candidate in item.get("candidates", ())
                if not candidate.get("context_only") or (confirmed and candidate["id"] == identity["top_cat_id"])
            ],
        })
    if not cloud:
        cloud_status = "disabled"
    elif (scene_uncertain and not cats) or (cats and not reviewed):
        cloud_status = "unavailable"
    elif scene_uncertain or reviewed < len(cats):
        cloud_status = "partial"
    else:
        cloud_status = "reviewed"
    return {
        "cloud_enabled": cloud,
        "cloud_status": cloud_status,
        "scene_status": "cats" if cats else "unconfirmed" if scene_uncertain or not cloud else "no_cat",
        "cats": cats,
    }


def review_queue(db):
    rows = db.execute(
        "SELECT s.id,f.area,CAST(f.observed_at AS TEXT) AS observed_at "
        "FROM sightings s JOIN frames f ON f.id=s.frame_id "
        "WHERE s.status='pending' ORDER BY s.id LIMIT 100"
    )
    return {"sightings": list(map(dict, rows)),
            "cats": list(map(dict, db.execute("SELECT id,name FROM cats ORDER BY name,id")))}


def read_body(env, limit, *, optional=False):
    try:
        size = int(env.get("CONTENT_LENGTH") or 0)
    except ValueError:
        raise Problem("请求长度无效。") from None
    if size > limit:
        raise Problem("请求超过上传限制。", 413)
    if size == 0 and optional:
        return b""
    if size <= 0:
        raise Problem("请求内容为空。")
    data = env["wsgi.input"].read(size)
    if len(data) != size:
        raise Problem("无法完整读取请求，请重新提交。")
    return data


def read_json(env, limit):
    try:
        return json.loads(read_body(env, limit))
    except (ValueError, UnicodeError):
        raise Problem("无法读取请求数据。") from None


def create_app(data_dir, service_token, dsn=None, *, start_worker=False):
    init(data_dir, dsn)
    folder = data_dir / "media"
    if start_worker:
        threading.Thread(target=jobs.worker, args=(dsn, folder, recognition_result), daemon=True).start()

    def authorized(env):
        supplied = env.get("HTTP_AUTHORIZATION", "").encode()
        if not service_token or not hmac.compare_digest(supplied, b"Bearer " + service_token.encode()):
            raise Problem("服务未授权。", 401)

    def internal_user(env):
        raw = env.get("HTTP_X_CAMPUS_CATS_USER", "")
        if not re.fullmatch(r"[0-9]{1,19}", raw) or not 0 < int(raw) < 2**63:
            raise Problem("缺少用户标识。", 401)
        return int(raw)

    def review_access(env):
        authorized(env)
        if env.get("HTTP_X_CAMPUS_CATS_REVIEWER") != "1":
            raise Problem("需要管理员权限。", 403)
        return internal_user(env)

    def dispatch(db, env, method, path):
        detail = DETAIL.fullmatch(path)
        media = MEDIA.fullmatch(path)
        recognition = RECOGNITION.fullmatch(path)
        ballot = BALLOT.fullmatch(path)
        review = REVIEW.fullmatch(path)
        if method == "GET" and path == "/health":
            db.execute("SELECT 1").fetchone()
            return 200, {"ok": True}
        if method == "GET" and path == "/api/home":
            if dsn:
                with db.conn.transaction():
                    db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
                    cats = catalog(db)
                    return 200, {"cats": list(cats.values()), "stats": stats(db, cats)}
            cats = catalog(db)
            return 200, {"cats": list(cats.values()), "stats": stats(db, cats)}
        if method == "GET" and detail:
            if dsn:
                with db.conn.transaction():
                    db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
                    return 200, public_detail(db, int(detail[1]))
            return 200, public_detail(db, int(detail[1]))
        if method in ("GET", "HEAD") and media:
            return 200, public_media(db, folder, media[1], int(media[2]))
        if recognition and dsn:
            authorized(env)
            user_id = internal_user(env)
            if method == "GET":
                return 200, jobs.read_job(db, user_id, recognition[1])
            if method == "PUT" and recognition[1] != "latest":
                return 202, jobs.admit(db, user_id, recognition[1], read_body(env, MAX_REQUEST, optional=True))
        if method == "POST" and path == "/internal/identify" and not dsn:
            authorized(env)
            body = read_json(env, MAX_REQUEST)
            result = recognition_result(db, folder, body)
            if result.get("cats") and env.get("HTTP_X_CAMPUS_CATS_USER"):
                try:
                    result["archive"] = archive.persist(db, folder, internal_user(env), body, result)
                except Exception as error:
                    logging.error("campus_cats archive failed error_type=%s", type(error).__name__)
                    result["archive"] = {"state": "error", "message": "档案暂未写入，请稍后重试。"}
            return 200, result
        if method == "GET" and path == "/internal/ballots":
            authorized(env)
            with catalog_write(db):
                return 200, archive.list_ballots(db, internal_user(env))
        if method == "POST" and ballot and ballot[2] == "vote":
            authorized(env)
            body = read_json(env, MAX_BALLOT_BODY)
            option_id = body.get("option_id") if isinstance(body, dict) else None
            if type(option_id) is not int or not 0 < option_id < 2**63:
                raise Problem("请选择一个投票选项。")
            with catalog_write(db):
                return 200, archive.vote(db, internal_user(env), int(ballot[1]), option_id)
        if method == "GET" and ballot and ballot[2] == "photo":
            authorized(env)
            internal_user(env)
            return 200, archive.ballot_photo(db, folder, int(ballot[1]))
        if method == "GET" and path == "/internal/reviews" and dsn:
            review_access(env)
            return 200, review_queue(db)
        if review and dsn:
            actor = review_access(env)
            sid = int(review[1])
            if method == "GET" and review[2]:
                row = db.execute("SELECT crop FROM sightings WHERE id=? AND status='pending'", (sid,)).fetchone()
                if row and MEDIA_NAME.fullmatch(row["crop"]):
                    try:
                        return 200, (folder / row["crop"]).read_bytes()
                    except FileNotFoundError:
                        pass
                raise Problem("照片不存在或已撤回。", 404)
            if method == "POST" and not review[2]:
                body = read_json(env, MAX_BALLOT_BODY)
                if not isinstance(body, dict) or body.get("action") not in ("match", "new", "reject"):
                    raise Problem("审核内容无效。")
                with catalog_write(db):
                    archive.ensure_user(db, actor)
                    result = review_identity(db, actor, sid, body)
                    if result["status"] != "pending":
                        db.execute("UPDATE ballots SET status='closed',closed_at=now(),resolution='reviewed' "
                                   "WHERE sighting_id=? AND status='open'", (sid,))
                    return 200, result
        raise Problem("接口不存在。", 404)

    def app(env, start_response):
        method, path = env["REQUEST_METHOD"], env["PATH_INFO"]
        request_id = env.get("HTTP_X_REQUEST_ID", "")
        if not re.fullmatch(r"[0-9A-Za-z_-]{1,80}", request_id):
            request_id = "-"
        content_type = "application/json; charset=utf-8"
        cache = "no-store"
        try:
            with closing(Postgres(dsn) if dsn else connect(data_dir / "campuscats.db")) as db:
                status, payload = dispatch(db, env, method, path)
            if isinstance(payload, bytes):
                content_type = "image/jpeg"
                # Public photos are addressed by stable IDs and disappear on a review reversal.
                cache = "public, max-age=300" if MEDIA.fullmatch(path) else "no-store"
            else:
                payload = json.dumps(payload, ensure_ascii=False).encode()
        except Problem as error:
            status = error.status
            payload = json.dumps({"message": error.public_message}, ensure_ascii=False).encode()
            if status >= 500:
                logging.warning("campus_cats handled error request_id=%s status=%s", request_id, status)
        except Exception as error:
            logging.error("campus_cats request failed request_id=%s error_type=%s",
                          request_id, type(error).__name__)
            status = 500
            payload = json.dumps({"message": "校园猫档案服务暂时不可用。"}, ensure_ascii=False).encode()
        start_response(f"{status} {HTTPStatus(status).phrase}", [
            ("Content-Type", content_type), ("Content-Length", str(len(payload))),
            ("Cache-Control", cache), ("X-Content-Type-Options", "nosniff"),
        ])
        return [b"" if method == "HEAD" else payload]

    return app


def create_from_env():
    token = os.environ["CAMPUS_CATS_SERVICE_TOKEN"].strip()
    dsn = os.environ["CAMPUS_CATS_DATABASE_URL"].strip()
    if not token or not dsn:
        raise RuntimeError("校园猫数据库地址和内部令牌不能为空。")
    return create_app(
        Path(os.environ.get("CAMPUSCATS_DATA_DIR", "data")).resolve(), token, dsn, start_worker=True,
    )


if __name__ == "__main__":
    from socketserver import ThreadingMixIn
    from wsgiref.simple_server import WSGIServer

    class LocalServer(ThreadingMixIn, WSGIServer):
        daemon_threads = True
        request_queue_size = 64

    with make_server("127.0.0.1", int(os.environ.get("CAMPUSCATS_PORT", "8096")),
                     create_from_env(), server_class=LocalServer) as server:
        server.serve_forever()
