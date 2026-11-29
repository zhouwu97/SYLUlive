"""Team-owned atlas and internal photo inference endpoints."""

import hmac
import json
import logging
import os
import re
import time
from contextlib import closing
from pathlib import Path
from wsgiref.simple_server import make_server
from http import HTTPStatus

import ai_vision
import archive
import detector
import clip_classifier
from catalog import catalog, connect, identify, migrate, stats
from media import Problem, canonical_photo

ROOT = Path(__file__).resolve().parent
MEDIA = re.compile(r"/media/(crop|thumb)/(\d{1,18})\.jpg")
BALLOT = re.compile(r"/internal/ballots/(\d{1,18})/(vote|photo)")
DETAIL = re.compile(r"/api/cats/(\d{1,18})")
MEDIA_NAME = re.compile(r"[0-9a-f]{64}\.jpg")
MAX_REQUEST = 9 * 1024 * 1024
MAX_BALLOT_BODY = 4096


def recognition_budget():
    try:
        return max(10.0, min(95.0, float(os.environ.get("CAMPUSCATS_RECOGNITION_BUDGET", "80"))))
    except ValueError:
        return 80.0


def init(data_dir):
    data_dir.mkdir(parents=True, exist_ok=True)
    (data_dir / "media").mkdir(exist_ok=True)
    with closing(connect(data_dir / "campuscats.db")) as db, db:
        db.executescript((ROOT / "schema.sql").read_text(encoding="utf-8"))
        migrate(db)


def public_detail(db, cat_id):
    cat = catalog(db).get(cat_id)
    if cat is None:
        raise Problem("档案不存在或已撤回。", 404)
    rows = db.execute(
        """SELECT s.id, s.cat_id, f.area, substr(f.observed_at,1,10) AS observed_at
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


def create_app(data_dir, service_token):
    init(data_dir)
    folder = data_dir / "media"

    def authorized(env):
        supplied = env.get("HTTP_AUTHORIZATION", "").encode()
        if not service_token or not hmac.compare_digest(supplied, b"Bearer " + service_token.encode()):
            raise Problem("服务未授权。", 401)

    def internal_user(env):
        raw = env.get("HTTP_X_CAMPUS_CATS_USER", "")
        if not raw.isdigit() or int(raw) <= 0:
            raise Problem("缺少用户标识。", 401)
        return int(raw)

    def app(env, start_response):
        method, path = env["REQUEST_METHOD"], env["PATH_INFO"]
        content_type = "application/json; charset=utf-8"
        cache = "no-store"
        try:
            with closing(connect(data_dir / "campuscats.db")) as db:
                detail = DETAIL.fullmatch(path)
                media = MEDIA.fullmatch(path)
                if method == "GET" and path == "/health":
                    payload = {"ok": True}
                elif method == "GET" and path == "/api/home":
                    cats = catalog(db)
                    payload = {"cats": list(cats.values()), "stats": stats(db, cats)}
                elif method == "GET" and detail:
                    payload = public_detail(db, int(detail[1]))
                elif method in ("GET", "HEAD") and media:
                    payload = public_media(db, folder, media[1], int(media[2]))
                    content_type = "image/jpeg"
                    cache = "public, max-age=300"
                elif method == "POST" and path == "/internal/identify":
                    authorized(env)
                    size = int(env.get("CONTENT_LENGTH") or 0)
                    if not 0 < size <= MAX_REQUEST:
                        raise Problem("照片超过上传限制或内容为空。", 413)
                    body = json.loads(env["wsgi.input"].read(size))
                    payload = recognition_result(db, folder, body)
                    raw_user = env.get("HTTP_X_CAMPUS_CATS_USER", "")
                    if payload.get("cats") and raw_user:
                        try:
                            payload["archive"] = archive.persist(db, folder, internal_user(env), body, payload)
                        except Problem as error:
                            logging.warning("Campus cats archive rejected: %s", error)
                            payload["archive"] = {"state": "error", "message": str(error)}
                        except Exception:
                            # 档案写入失败不能丢掉已完成的识别结果，客户端仍可展示候选。
                            logging.exception("Campus cats archive failed")
                            payload["archive"] = {"state": "error", "message": "档案暂未写入，请稍后重试。"}
                elif method == "GET" and path == "/internal/ballots":
                    authorized(env)
                    payload = archive.list_ballots(db, internal_user(env))
                    db.commit()
                elif method == "POST" and BALLOT.fullmatch(path):
                    authorized(env)
                    match = BALLOT.fullmatch(path)
                    ballot_id = int(match[1])
                    if match[2] == "photo":
                        raise Problem("接口不存在。", 404)
                    size = int(env.get("CONTENT_LENGTH") or 0)
                    if not 0 < size <= MAX_BALLOT_BODY:
                        raise Problem("投票内容无效。", 400)
                    body = json.loads(env["wsgi.input"].read(size))
                    option_id = body.get("option_id") if isinstance(body, dict) else None
                    if type(option_id) is not int or option_id <= 0:
                        raise Problem("请选择一个投票选项。")
                    payload = archive.vote(db, internal_user(env), ballot_id, option_id)
                    db.commit()
                elif method == "GET" and BALLOT.fullmatch(path):
                    authorized(env)
                    match = BALLOT.fullmatch(path)
                    if match[2] != "photo":
                        raise Problem("接口不存在。", 404)
                    payload = archive.ballot_photo(db, folder, int(match[1]))
                    content_type = "image/jpeg"
                    cache = "private, max-age=300"
                else:
                    raise Problem("接口不存在。", 404)
            status = 200
        except Problem as error:
            status, payload = error.status, {"message": str(error)}
        except (ValueError, UnicodeError):
            status, payload = 400, {"message": "无法读取请求数据。"}
        except Exception:
            logging.exception("Campus cats request failed: %s", path)
            status, payload = 500, {"message": "校园猫档案服务暂时不可用。"}
        if not isinstance(payload, bytes):
            payload = json.dumps(payload, ensure_ascii=False).encode()
        start_response(f"{status} {HTTPStatus(status).phrase}", [
            ("Content-Type", content_type), ("Content-Length", str(len(payload))),
            ("Cache-Control", cache), ("X-Content-Type-Options", "nosniff"),
        ])
        return [b"" if method == "HEAD" else payload]

    return app


def create_from_env():
    return create_app(
        Path(os.environ.get("CAMPUSCATS_DATA_DIR", "data")).resolve(),
        os.environ.get("CAMPUS_CATS_SERVICE_TOKEN", ""),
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
