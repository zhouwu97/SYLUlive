import base64
import io
import sqlite3
import tempfile
import time
import unittest
from pathlib import Path

from PIL import Image

import archive
from catalog import connect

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


if __name__ == "__main__":
    unittest.main()
