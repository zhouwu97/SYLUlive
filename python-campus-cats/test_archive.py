import base64
import io
import json
import os
import threading
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from unittest.mock import patch
from urllib.parse import urlsplit
from wsgiref.util import setup_testing_defaults
import tempfile
import time
import unittest
from pathlib import Path

from PIL import Image

import archive
import jobs
from migrate_sqlite import import_sqlite, prune_orphans
from service import create_app, init
from storage import Postgres, migrate_postgres
from vision import MODEL_VERSION
from catalog import connect, references

ROOT = Path(__file__).resolve().parent


def photo(seed):
    image = Image.new("RGB", (640, 480), (40 + seed, 90, 120 + seed))
    pixels = image.load()
    for x in range(0, 640, 7):
        for y in range(0, 480, 5):
            pixels[x, y] = ((x * seed) % 255, (y * 3) % 255, (x + y) % 255)
    buffer = io.BytesIO()
    image.save(buffer, format="JPEG", quality=90)
    return base64.b64encode(buffer.getvalue()).decode()


class ArchiveDecisionTests(unittest.TestCase):
    def test_thresholds_choose_attach_new_or_ballot(self):
        attach = archive.decide([{"id": 4, "name": "大橘", "similarity": 0.92}])
        self.assertEqual(attach["decision"], "attach")
        self.assertEqual(attach["cat_id"], 4)
        self.assertAlmostEqual(attach["probability"], 0.92)

        created = archive.options_for([{"id": 4, "name": "大橘", "similarity": 0.12}])
        self.assertEqual(created[-1]["cat_id"], None)
        self.assertAlmostEqual(created[-1]["probability"], 0.88)
        self.assertEqual(archive.decide([{"id": 4, "similarity": 0.12}])["decision"], "new")

        voted = archive.decide([
            {"id": 4, "name": "大橘", "similarity": 0.55},
            {"id": 7, "name": "小黑", "similarity": 0.4},
        ])
        self.assertEqual(voted["decision"], "ballot")

        empty = archive.decide([])
        self.assertEqual(empty["decision"], "new")

        just_below = archive.decide([{"id": 4, "similarity": 0.69}])
        self.assertEqual(just_below["decision"], "ballot")


class ArchiveDatabaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.data = Path(self.temp.name)
        (self.data / "media").mkdir()
        self.db = connect(self.data / "campuscats.db")
        self.db.executescript((ROOT / "schema.sql").read_text(encoding="utf-8"))
        archive.ensure_user(self.db, 1)
        self.cat = self.db.execute(
            "INSERT INTO cats(name,coat) VALUES('大橘','橘猫') RETURNING id"
        ).fetchone()["id"]
        self.db.commit()

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_persist_auto_attach_and_new_cat(self):
        result = {"cats": [
            {"box": [0.1, 0.1, 0.5, 0.7], "coat_hint": "橘猫",
             "candidates": [{"id": self.cat, "name": "大橘", "similarity": 0.95}]},
        ]}
        body = {"photo": photo(3), "area": "北区"}
        outcome = archive.persist(self.db, self.data / "media", 1, body, result)
        self.assertEqual(outcome["state"], "archived")
        self.assertEqual(outcome["items"][0]["decision"], "attach")
        row = self.db.execute(
            "SELECT status,cat_id FROM sightings WHERE id=?", (outcome["items"][0]["sighting_id"],)
        ).fetchone()
        self.assertEqual((row["status"], row["cat_id"]), ("confirmed", self.cat))

        created = {"cats": [
            {"box": [0.2, 0.2, 0.4, 0.6], "coat_hint": "狸花",
             "candidates": []},
        ]}
        outcome = archive.persist(self.db, self.data / "media", 1, {"photo": photo(9)}, created)
        item = outcome["items"][0]
        self.assertEqual(item["decision"], "new")
        cat = self.db.execute("SELECT name,coat FROM cats WHERE id=?", (item["cat_id"],)).fetchone()
        self.assertEqual(cat["name"], f"校园猫 #{item['cat_id']}")
        self.assertEqual(cat["coat"], "狸花")

    def test_ballot_vote_and_winner_attaches(self):
        result = {"cats": [
            {"box": [0.1, 0.1, 0.5, 0.7], "candidates": [{"id": self.cat, "name": "大橘", "similarity": 0.5}]},
        ]}
        outcome = archive.persist(self.db, self.data / "media", 1, {"photo": photo(5)}, result)
        item = outcome["items"][0]
        self.assertEqual(item["decision"], "ballot")
        ballots = archive.list_ballots(self.db, 1)["ballots"]
        self.assertEqual(len(ballots), 1)
        options = ballots[0]["options"]
        cat_option = next(option for option in options if option["cat_id"] == self.cat)
        archive.vote(self.db, 1, item["ballot_id"], cat_option["id"])
        self.db.execute("UPDATE ballots SET expires_at=? WHERE id=?", (int(time.time()) - 1, item["ballot_id"]))
        self.db.commit()
        archive.list_ballots(self.db, 1)
        ballot = self.db.execute("SELECT status,winner_option_id FROM ballots WHERE id=?", (item["ballot_id"],)).fetchone()
        self.assertEqual(ballot["status"], "closed")
        row = self.db.execute("SELECT status,cat_id FROM sightings WHERE id=?", (item["sighting_id"],)).fetchone()
        self.assertEqual((row["status"], row["cat_id"]), ("confirmed", self.cat))

    def test_ballot_can_create_a_new_cat(self):
        result = {"cats": [
            {"box": [0.1, 0.1, 0.5, 0.7], "candidates": [{"id": self.cat, "name": "大橘", "similarity": 0.5}]},
        ]}
        outcome = archive.persist(self.db, self.data / "media", 1, {"photo": photo(11)}, result)
        item = outcome["items"][0]
        ballots = archive.list_ballots(self.db, 1)["ballots"]
        new_option = next(option for option in ballots[0]["options"] if option["cat_id"] is None)
        archive.vote(self.db, 1, item["ballot_id"], new_option["id"])
        self.db.execute("UPDATE ballots SET expires_at=? WHERE id=?", (int(time.time()) - 1, item["ballot_id"]))
        self.db.commit()
        archive.list_ballots(self.db, 1)
        row = self.db.execute(
            "SELECT s.status,s.cat_id,c.name FROM sightings s JOIN cats c ON c.id=s.cat_id WHERE s.id=?",
            (item["sighting_id"],),
        ).fetchone()
        self.assertEqual(row["status"], "confirmed")
        self.assertTrue(row["name"].startswith("校园猫 #"))


@unittest.skipUnless(os.getenv("CAMPUS_CATS_TEST_DSN"), "Requires isolated PostgreSQL")
class PostgresArchiveTests(unittest.TestCase):
    def setUp(self):
        import psycopg
        self.dsn = os.environ["CAMPUS_CATS_TEST_DSN"]
        url = urlsplit(self.dsn)
        if url.hostname != "127.0.0.1" or url.path != "/campus_cats_test":
            self.fail("Requires the disposable loopback campus_cats_test database")
        with psycopg.connect(self.dsn, autocommit=True) as db:
            db.execute("DROP SCHEMA public CASCADE")
            db.execute("CREATE SCHEMA public")
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.data = Path(folder.name)
        self.app = create_app(self.data, "fixture", self.dsn)
        self.media = self.data / "media"

    def call(self, method, path, *, user=1, reviewer=False, body=None, app=None):
        env = {}
        setup_testing_defaults(env)
        env.update(REQUEST_METHOD=method, PATH_INFO=path,
                   HTTP_AUTHORIZATION="Bearer fixture", HTTP_X_CAMPUS_CATS_USER=str(user))
        if reviewer:
            env["HTTP_X_CAMPUS_CATS_REVIEWER"] = "1"
        if body is not None:
            data = json.dumps(body).encode()
            env.update(CONTENT_LENGTH=str(len(data)))
            env["wsgi.input"] = io.BytesIO(data)
        status = []
        payload = b"".join((app or self.app)(env, lambda line, headers: status.append(int(line.split()[0]))))
        return status[0], payload if path.endswith(".jpg") else json.loads(payload)

    def race(self, entries, action):
        gate = threading.Barrier(len(entries))
        def run(entry):
            gate.wait(timeout=10)
            return action(entry)
        with ThreadPoolExecutor(max_workers=len(entries)) as pool:
            return list(pool.map(run, entries))

    def create_ballot(self, seed):
        with closing(Postgres(self.dsn)) as db:
            cat = db.execute("INSERT INTO cats(name) VALUES('测试猫') RETURNING id").fetchone()["id"]
            result = {"cats": [{"box": [0.1, 0.1, 0.5, 0.7],
                                "candidates": [{"id": cat, "similarity": 0.5}]}]}
            item = archive.persist(db, self.media, 1, {"photo": photo(seed)}, result)["items"][0]
            options = db.execute("SELECT id FROM ballot_options WHERE ballot_id=? ORDER BY id",
                                 (item["ballot_id"],)).fetchall()
            return item, [row["id"] for row in options]

    def test_schema_is_repeatable(self):
        with closing(Postgres(self.dsn)) as db:
            migrate_postgres(db)
            self.assertEqual(2, db.execute("SELECT count(*) AS n FROM campus_cats_schema_migrations").fetchone()["n"])

    def test_concurrent_voters_and_option_membership(self):
        item, options = self.create_ballot(6)
        _, unrelated = self.create_ballot(7)
        endpoint = f"/internal/ballots/{item['ballot_id']}/vote"
        entries = [(i, options[i % 2]) for i in range(1, 13)] + [(1, options[0])] * 4
        resolved = self.race(entries, lambda v: self.call("POST", endpoint, user=v[0], body={"option_id": v[1]}))
        self.assertEqual([200] * 16, [code for code, _ in resolved])
        self.assertEqual(400, self.call("POST", endpoint, body={"option_id": unrelated[0]})[0])
        self.assertEqual(200, self.call("POST", endpoint, body={"option_id": options[1]})[0])
        with closing(Postgres(self.dsn)) as db:
            result = db.execute("SELECT user_id,option_id FROM ballot_votes WHERE ballot_id=?",
                                (item["ballot_id"],)).fetchall()
            self.assertEqual(12, len(result))
            self.assertEqual(options[1], {row["user_id"]: row["option_id"] for row in result}[1])
            tied = archive._option_rows(db, item["ballot_id"])
            self.assertEqual([6, 6], [row["votes"] for row in tied])
            self.assertEqual(options[0], archive._winner(tied)["id"])
            with self.assertRaisesRegex(Exception, "foreign key"):
                db.execute("UPDATE ballot_votes SET option_id=? WHERE ballot_id=? AND user_id=1",
                           (unrelated[0], item["ballot_id"]))
        self.assertEqual(200, self.call("POST", endpoint, user=2, body={"option_id": options[1]})[0])
        with closing(Postgres(self.dsn)) as db:
            db.execute("UPDATE ballots SET expires_at=1 WHERE id=?", (item["ballot_id"],))
        self.assertEqual([200] * 4, [code for code, _ in self.race(
            range(1, 5), lambda user: self.call("GET", "/internal/ballots", user=user))])
        with closing(Postgres(self.dsn)) as db:
            result = db.execute("SELECT status,winner_option_id FROM ballots WHERE id=?",
                                (item["ballot_id"],)).fetchone()
            self.assertEqual({"status": "closed", "winner_option_id": options[1]}, result)
            self.assertEqual(1, db.execute("SELECT count(*) AS n FROM audit WHERE target=? AND after_state LIKE ?",
                                          (item["sighting_id"], '["confirmed"%')).fetchone()["n"])

    def test_two_reviewers_compete_for_one_sighting(self):
        item, _ = self.create_ballot(8)
        endpoint = f"/internal/reviews/{item['sighting_id']}"
        self.assertEqual(403, self.call("GET", "/internal/reviews")[0])
        body = {"action":"reject", "reason":"fixture"}
        self.assertEqual(403, self.call("POST", endpoint, body=body)[0])
        seen = self.race([2, 3], lambda actor: self.call("POST", endpoint, user=actor, reviewer=True, body=body))
        self.assertEqual([200, 409], sorted(code for code, _ in seen))
        with closing(Postgres(self.dsn)) as db:
            self.assertEqual("rejected", db.execute("SELECT status FROM sightings").fetchone()["status"])
            self.assertEqual("closed", db.execute("SELECT status FROM ballots").fetchone()["status"])
            self.assertEqual(1, db.execute("SELECT count(*) AS n FROM audit WHERE kind='identity'").fetchone()["n"])

    def test_retry_multiple_workers_and_expired_lease(self):
        task = "/internal/recognitions/cats-" + "a" * 32
        body = {"photo": photo(10), "cloud_photo": True}
        results = self.race(range(8), lambda _: self.call("PUT", task, body=body))
        self.assertEqual([202] * 8, [code for code, _ in results])
        self.assertEqual(404, self.call("GET", task, user=2)[0])
        reloaded = create_app(self.data, "fixture", self.dsn)
        self.assertEqual("queued", self.call("GET", task, app=reloaded)[1]["state"])
        def claim(_):
            with closing(Postgres(self.dsn)) as db:
                return jobs.claim(db)
        job, = [result for result in self.race(range(4), claim) if result]
        with closing(Postgres(self.dsn)) as db:
            result = {"cats": [{"box": [0.1, 0.1, 0.5, 0.7], "candidates": []}]}
            self.assertTrue(jobs.process(db, job, self.media, lambda *_: result))
            self.assertFalse(jobs.finish(db, job, {}, "done", self.media))
            self.assertEqual(1, db.execute("SELECT count(*) AS n FROM frames").fetchone()["n"])
            self.assertIsNone(db.execute("SELECT photo FROM recognition_jobs").fetchone()["photo"])
        self.assertEqual("done", self.call("PUT", task)[1]["state"])
        self.assertEqual("done", self.call("GET", "/internal/recognitions/latest")[1]["state"])

        endpoint = "/internal/recognitions/cats-" + "b" * 32
        self.assertEqual(202, self.call("PUT", endpoint, body=body)[0])
        job = claim(None)
        with closing(Postgres(self.dsn)) as db:
            db.execute("UPDATE recognition_jobs SET lease_until=now()-interval '1 second' WHERE state='running'")
            self.assertIsNone(jobs.claim(db))
            self.assertFalse(jobs.finish(db, job, {}, "done", self.media))
        self.assertEqual("failed", self.call("GET", endpoint)[1]["state"])

    def test_queue_and_account_limits_are_shared(self):
        prefix = "/internal/recognitions/cats-"
        def submit(i):
            return self.call("PUT", prefix + f"{i:032x}", body={"photo":"fixture"})
        def run_queued():
            with closing(Postgres(self.dsn)) as db:
                while (job := jobs.claim(db)) is not None:
                    jobs.finish(db, job, {"cats":[]}, "done", self.media)
        self.assertEqual([202] * 4 + [503] * 4, sorted(code for code, _ in self.race(range(8), submit)))
        run_queued()
        self.assertEqual([202] * 2 + [429] * 2, sorted(code for code, _ in self.race(range(8, 12), submit)))
        self.assertEqual(202, self.call("PUT", prefix + "f" * 32, user=2, body={"photo":"fixture"})[0])

    def test_media_failure_rolls_back_and_shared_file_survives(self):
        item, _ = self.create_ballot(11)
        with closing(Postgres(self.dsn)) as db:
            crop = db.execute("SELECT crop FROM sightings WHERE id=?", (item["sighting_id"],)).fetchone()["crop"]
            with patch("archive.save_media", side_effect=OSError("fixture-private-path")):
                with self.assertRaises(OSError):
                    archive.persist(db, self.media, 2, {"photo":photo(12)}, {
                        "cats":[{"box":[0.1,0.1,0.5,0.7],"candidates":[]}]})
            self.assertEqual(1, db.execute("SELECT count(*) AS n FROM frames").fetchone()["n"])
            self.assertTrue((self.media / crop).is_file())

    def test_import_rollback_retry_identity_and_public_media(self):
        source = self.data / "legacy"
        init(source)
        with closing(connect(source / "campuscats.db")) as db:
            archive.ensure_user(db, 1)
            item = archive.persist(db, source / "media", 1, {"photo": photo(13)}, {"cats":[
                {"box":[0.1,0.1,0.5,0.7],"candidates":[]}]})["items"][0]
            cat_id = item["cat_id"]
            sid = item["sighting_id"]
            archive.ensure_user(db, 5)
            archive.ensure_user(db, 6)
            second = archive.persist(db, source / "media", 6, {"photo":photo(14)}, {"cats":[
                {"box":[0.1,0.1,0.5,0.7],"candidates":[{"id":cat_id,"similarity":0.5}]}]})["items"][0]
            option = db.execute("SELECT id FROM ballot_options WHERE ballot_id=? ORDER BY id",
                                (second["ballot_id"],)).fetchone()["id"]
            archive.vote(db, 5, second["ballot_id"], option)
            db.execute("UPDATE users SET email='legacy@example.invalid' WHERE id=1")
            db.execute("UPDATE cats SET cover_sighting_id=? WHERE id=?", (sid, cat_id))
            db.execute("UPDATE sightings SET analysis=? WHERE id=?",
                       (json.dumps({"usable":True,"version":MODEL_VERSION}),sid))
            db.execute("UPDATE frames SET observed_at='2026-11-26T00:02:00' WHERE id=1")
            db.commit()
        def migrate():
            return import_sqlite(source / "campuscats.db", source / "media", self.media,
                                 self.dsn, "Asia/Shanghai")
        with patch("migrate_sqlite.save_media", side_effect=OSError("fixture")):
            with self.assertRaises(OSError):
                migrate()
        with closing(connect(source / "campuscats.db")) as db:
            db.execute("UPDATE ballots SET winner_option_id=999")
            db.commit()
        with self.assertRaisesRegex(Exception, "foreign key"):
            migrate()
        with closing(Postgres(self.dsn)) as db:
            for table in ("frames", "ballot_votes", "legacy_import"):
                self.assertEqual(0, db.execute(f"SELECT count(*) AS n FROM {table}").fetchone()["n"])
        with closing(connect(source / "campuscats.db")) as db:
            db.execute("UPDATE ballots SET winner_option_id=NULL")
            db.commit()
        counts, imported = migrate()
        self.assertTrue(imported)
        self.assertEqual((counts, False), migrate())
        self.assertEqual((2,2,1,1), tuple(counts[k] for k in ("frames","sightings","ballots","ballot_votes")))
        self.assertEqual(200, self.call("GET", f"/media/thumb/{sid}.jpg")[0])
        public = self.call("GET", f"/api/cats/{cat_id}")[1]
        self.assertEqual(sid, public["cat"]["cover_sighting_id"])
        self.assertEqual("2026-11-26", public["sightings"][0]["observed_at"])
        with closing(Postgres(self.dsn)) as db:
            self.assertEqual({"user_id":-1, "observed_at":"2026-11-25T16:02:00+00:00"},
                             db.execute("SELECT user_id,observed_at FROM frames WHERE id=1").fetchone())
            self.assertEqual(option, db.execute("SELECT option_id FROM ballot_votes WHERE user_id=5").fetchone()["option_id"])
            self.assertEqual("2026-11-26", references(db)[0][1]["day"])
            self.assertGreater(db.execute("INSERT INTO cats(name) VALUES('新猫') RETURNING id").fetchone()["id"], cat_id)
        orphan = self.media / ("f" * 64 + ".jpg")
        orphan.write_bytes(b"fixture")
        self.assertEqual(1, prune_orphans(self.dsn, self.media, False))
        self.assertTrue(orphan.is_file())
        self.assertEqual(1, prune_orphans(self.dsn, self.media, True))
        self.assertEqual(200, self.call("GET", f"/media/thumb/{sid}.jpg")[0])


if __name__ == "__main__":
    unittest.main()
