import base64
import io
import json
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import patch
from wsgiref.util import setup_testing_defaults

from PIL import Image

import ai_vision
import catalog
import face_match
from catalog import connect
from import_atlas import import_atlas
from media import Problem, jpeg_bytes, media_name
from service import create_app, init


class CampusCatsServiceTests(unittest.TestCase):
    def setUp(self):
        area = tempfile.TemporaryDirectory()
        self.addCleanup(area.cleanup)
        self.root = Path(area.name)
        self.source = self.root / "legacy"
        init(self.source)
        self.photo = jpeg_bytes(Image.new("RGB", (100, 100), "orange"), 100)
        query = Image.new("RGB", (100, 100), "orange")
        query.paste("white", (0, 0, 30, 60))
        self.query = base64.b64encode(jpeg_bytes(query, 100)).decode()
        crop = media_name(self.photo)
        (self.source / "media" / crop).write_bytes(self.photo)
        with closing(connect(self.source / "campuscats.db")) as db, db:
            db.execute("INSERT INTO users(id,email,nickname,salt,password_hash,recovery_hash) VALUES (5,'private@example.invalid','私有账户',X'',X'','')")
            db.execute("INSERT INTO cats(id,name) VALUES (11,'测试橘猫')")
            db.execute("INSERT INTO frames(id,user_id,request_id,request_hash,image,area,note,observed_at,latitude,longitude) VALUES (7,5,'a','','private.jpeg','教学楼','私有备注','2026-11-26T12:30:00',41.7,123.5)")
            db.execute("INSERT INTO sightings(id,frame_id,box,crop,analysis,status,cat_id) VALUES (7,7,'[0,0,1,1]',?,'{}','confirmed',11)", (crop,))
            db.execute("INSERT INTO sightings(id,frame_id,box,crop,analysis,status) VALUES (8,7,'[0,0,1,1]',?,'{}','pending')", (crop,))
        self.app = create_app(self.source, "service-fixture")

    def call(self, path, *, app=None, token="", photo=None):
        env = {}
        setup_testing_defaults(env)
        env["PATH_INFO"] = path
        if photo is not None:
            body = json.dumps({"photo": photo, "cloud_photo": True}).encode()
            env.update(REQUEST_METHOD="POST", CONTENT_LENGTH=str(len(body)),
                       HTTP_AUTHORIZATION=f"Bearer {token}")
            env["wsgi.input"] = io.BytesIO(body)
        status = []
        response = b"".join((app or self.app)(env, lambda line, _: status.append(int(line.split()[0]))))
        return status[0], response

    def test_public_routes_and_selective_migration(self):
        target = self.root / "team"
        self.assertEqual((1, 1), import_atlas(self.source / "campuscats.db", self.source / "media", target, [11]))
        app = create_app(target, "service-fixture")
        code, detail = self.call("/api/cats/11", app=app)
        self.assertEqual(200, code)
        sightings = json.loads(detail)["sightings"]
        self.assertEqual([7], [row["id"] for row in sightings])
        self.assertEqual("2026-11-26", sightings[0]["observed_at"])
        self.assertFalse({"note", "latitude", "longitude"} & sightings[0].keys())
        self.assertEqual(200, self.call("/api/home", app=app)[0])
        self.assertEqual(200, self.call("/media/thumb/7.jpg", app=app)[0])
        self.assertEqual(404, self.call("/media/frame/7.jpg", app=app)[0])
        self.assertEqual(404, self.call("/media/crop/8.jpg")[0])
        with closing(connect(target / "campuscats.db")) as db:
            self.assertIsNone(db.execute("SELECT id FROM users WHERE id=5").fetchone())
            self.assertIsNone(db.execute("SELECT 1 FROM sqlite_master WHERE name='agent_providers'").fetchone())

    def test_internal_exception_details_stay_out_of_response_and_logs(self):
        for failure in (ValueError("secret-path"), RuntimeError("secret-path"), Problem("secret-path", 500)):
            with self.subTest(kind=type(failure)), patch("service.catalog", side_effect=failure):
                with self.assertLogs(level="WARNING") as captured:
                    code, response = self.call("/api/home")
                self.assertEqual(500, code)
                self.assertEqual({"message": "校园猫档案服务暂时不可用。"}, json.loads(response))
                self.assertNotIn("secret-path", " ".join(captured.output))
        code, response = self.call("/api/cats/900")
        self.assertEqual((404, {"message": "档案不存在或已撤回。"}), (code, json.loads(response)))

    def test_offline_photo_validation(self):
        photo = self.query
        self.assertEqual(401, self.call("/internal/identify", photo=photo)[0])
        with patch("service.ai_vision.has_cloud_vlm", return_value=False), patch("service.detector.is_enabled", return_value=False), patch("service.clip_classifier.is_enabled", return_value=False):
            self.assertEqual(400, self.call("/internal/identify", photo="bad", token="service-fixture")[0])
            code, result = self.call("/internal/identify", photo=photo, token="service-fixture")
            self.assertEqual(200, code)
            self.assertEqual("unavailable", json.loads(result)["scene_status"])

    def test_vision_only_uses_the_team_gateway_configuration(self):
        legacy = {"CAMPUSCATS_LLM_API_KEY": "legacy-key"}
        with patch.dict("os.environ", legacy, clear=True):
            self.assertFalse(ai_vision.has_cloud_vlm())
        new = {"AI_ENABLED": "true", "AI_BASE_URL": "https://gateway.example.invalid/v1", "AI_API_KEY": "fixture-key",
               "AI_VISION_MODEL": "vision-alias"}
        with patch.dict("os.environ", new, clear=True):
            cfg = ai_vision.llm_config()
            self.assertTrue(cfg["enabled"])
            self.assertEqual("vision-alias", cfg["vision_model"])
        with patch.dict("os.environ", dict(new, AI_BASE_URL="http://external.example.invalid"), clear=True):
            self.assertFalse(ai_vision.has_cloud_vlm())
        with patch.dict("os.environ", dict(new, AI_ENABLED="false"), clear=True):
            self.assertFalse(ai_vision.has_cloud_vlm())

    def test_cloud_review_handles_multiple_subjects_and_keeps_local_candidates_unconfirmed(self):
        found = {"box": [0, 0, 0.4, 1], "record_status": {"status": "possible_match", "top_cat_id": 11, "top_cat_name": "测试橘猫"}}
        confirmed = dict(found, vlm_compare={"source": "vlm", "is_cat": True, "verdict": "same_cat"}, ai_profile={"source": "vlm", "is_cat": True, "breed": "英短"})
        uncertain = dict(found, box=[0.5, 0, 0.5, 1], ai_profile={"source": "vlm", "is_cat": True})
        with patch("service.ai_vision.has_cloud_vlm", return_value=True), patch("service.detector.is_enabled", return_value=True), patch("service.identify", side_effect=[{"results": []}, {"results": [confirmed, uncertain, found, {"not_cat": True}]}]) as identify:
            code, result = self.call("/internal/identify", photo=self.query, token="service-fixture")
        self.assertEqual(200, code)
        self.assertEqual("cloud_review", identify.call_args.args[1]["box_mode"])
        first, second = identify.call_args_list
        self.assertIs(first.kwargs["image"], second.kwargs["image"])
        self.assertEqual(first.kwargs["deadline"], second.kwargs["deadline"])
        cats = json.loads(result)["cats"]
        self.assertEqual(["possible_match", "unconfirmed"], [cat["status"] for cat in cats])
        self.assertEqual([11, None], [cat["cat_id"] for cat in cats])
        self.assertEqual("英短", cats[0]["breed_hint"])
        self.assertEqual("partial", json.loads(result)["cloud_status"])

    def test_uniform_image_cannot_produce_a_cat_even_with_a_cloud_model(self):
        with patch("service.ai_vision.has_cloud_vlm", return_value=True), patch("service.identify") as identify:
            code, raw = self.call("/internal/identify", photo=base64.b64encode(self.photo).decode(), token="service-fixture")
        self.assertEqual(200, code)
        self.assertEqual("no_cat", json.loads(raw)["scene_status"])
        self.assertEqual([], json.loads(raw)["cats"])
        identify.assert_not_called()

    def test_low_contrast_does_not_claim_a_cat_or_rule_out_an_underexposed_cat(self):
        image = Image.new("RGB", (100, 100), (10, 10, 10))
        image.paste((15, 15, 15), (0, 0, 50, 100))
        photo = base64.b64encode(jpeg_bytes(image, 100)).decode()
        with patch("service.ai_vision.has_cloud_vlm", return_value=True), patch("service.identify") as identify:
            code, raw = self.call("/internal/identify", photo=photo, token="service-fixture")
        self.assertEqual(200, code)
        self.assertEqual("unconfirmed", json.loads(raw)["scene_status"])
        self.assertEqual("low_contrast", json.loads(raw)["scene_reason"])
        identify.assert_not_called()

    def test_provider_cannot_confirm_from_malformed_species_index_or_confidence(self):
        photo = Image.new("RGB", (50, 50))
        pair = [{"crop": photo}]
        valid = {"is_cat": True, "verdict": "same_cat", "best_candidate_index": 1, "confidence": .9}
        cfg = {"enabled": True, "vision_model": "fixture", "timeout": 5}
        for changed, expected in (({"is_cat": "false"}, None), ({"best_candidate_index": True}, "uncertain"),
                                  ({"best_candidate_index": 1.7}, "uncertain"), ({"confidence": float("nan")}, 0.0),
                                  ({"confidence": True}, 0.0), ({}, .9)):
            raw = {"choices": [{"message": {"content": json.dumps(dict(valid, **changed))}}]}
            with self.subTest(changed=changed), patch("ai_vision.llm_config", return_value=cfg), patch("ai_vision._gateway_completion", return_value=raw):
                parsed = ai_vision.compare_candidates_vlm(photo, pair, allow_remote=True)
                if expected is None:
                    self.assertIsNone(parsed)
                    self.assertIsNone(ai_vision._vision_result(raw, "fixture"))
                elif isinstance(expected, str):
                    self.assertEqual(expected, parsed["verdict"])
                else:
                    self.assertEqual(expected, parsed["confidence"])

    def test_cloud_timeout_is_visible_and_cannot_assign_an_identity(self):
        found = {"box": [0, 0, 1, 1], "record_status": {"status": "possible_match", "top_cat_id": 11}}
        with patch("service.ai_vision.has_cloud_vlm", return_value=True), patch("service.detector.is_enabled", return_value=True), patch("service.identify", return_value={"results": [found]}):
            code, result = self.call("/internal/identify", photo=self.query, token="service-fixture")
        self.assertEqual(200, code)
        result = json.loads(result)
        self.assertEqual("unavailable", result["cloud_status"])
        self.assertIsNone(result["cats"][0]["cat_id"])

    def test_upload_rejects_uniform_photo_before_creating_a_frame(self):
        photo = "data:image/jpeg;base64," + base64.b64encode(self.photo).decode()
        body = {"request_id": "uniform-upload", "area": "测试区域", "photo": photo, "boxes": [[0, 0, 1, 1]]}
        with closing(connect(self.source / "campuscats.db")) as db, db:
            with self.assertRaises(catalog.Problem) as caught:
                catalog.upload(db, self.source / "media", 5, body)
        self.assertEqual(422, caught.exception.status)
        with closing(connect(self.source / "campuscats.db")) as db:
            row = db.execute("SELECT id FROM frames WHERE request_id='uniform-upload'").fetchone()
        self.assertIsNone(row)

    def test_team_reference_uses_saved_crop_for_local_marking_check(self):
        folder = self.source / "media"
        saved = media_name(self.photo)
        ref = {"_reference_id": 7, "crop_file": saved, "frame": "import-7", "box": (.2, .3, .5, .4)}
        candidate = {"id": 11, "reference_id": 7, "distance": .2, "similarity": .6}
        with patch("face_match.cv2", object()), patch("face_match.face_features", return_value=None), patch("face_match.body_features", return_value=object()), patch("face_match.reference_body_features") as load, patch("face_match.body_correspondence_score", return_value=20):
            result = face_match.rerank_with_local_features(None, [candidate], [(11, ref)], folder)
        load.assert_called_once_with(folder / saved, (0, 0, 1, 1))
        self.assertEqual(20, result[0]["local_inliers"])

    def test_single_cat_context_only_fills_vacant_reference_slots(self):
        primary = [{"id": 11}, {"id": 12}]
        with patch("catalog.analyze_crop", return_value={}), patch("catalog.matched_profiles", return_value=[{"id": 12}, {"id": 15}, {"id": 14}]):
            merged = catalog.supplement_cloud_candidates(None, primary, [], {}, "")
        self.assertEqual(primary + [{"id": 15, "context_only": True}], merged)

    def test_supplementary_candidates_are_visible_only_when_selected_by_cloud(self):
        row = {"box": [0, 0, 1, 1], "candidates": [{"id": 11}, {"id": 12, "context_only": True}],
               "record_status": {"status": "possible_match", "top_cat_id": 12, "top_cat_name": "测试猫"}}
        for verdict, visible in (("same_cat", [11, 12]), ("uncertain", [11])):
            item = dict(row, vlm_compare={"source": "vlm", "is_cat": True, "verdict": verdict})
            with self.subTest(verdict=verdict), patch("service.ai_vision.has_cloud_vlm", return_value=True), patch("service.detector.is_enabled", return_value=True), patch("service.identify", return_value={"results": [item]}):
                code, raw = self.call("/internal/identify", photo=self.query, token="service-fixture")
            self.assertEqual(200, code)
            self.assertEqual(visible, [c["id"] for c in json.loads(raw)["cats"][0]["candidates"]])


if __name__ == "__main__":
    unittest.main()
