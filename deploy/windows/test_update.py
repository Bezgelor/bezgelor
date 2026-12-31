"""Check the offline world-copy boundary without a game or database."""
import importlib.util
import http.client
import threading
import urllib.parse
import os
import sys
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

os.environ.setdefault("SystemRoot", "/")
sys.path.insert(0, str(Path(__file__).resolve().parent))
spec = importlib.util.spec_from_file_location("worker", Path(__file__).with_name("local.py"))
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)


class UpgradeTest(unittest.TestCase):
    def test_packaged_creatures_turn_smoothly(self):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, CREATURE_TURN="snap"):
            world = Path(tmp)
            (world / "keys.json").write_text('{"postgres":"test","secret":"test","cloak":"test"}')
            self.assertEqual(worker.environment(world).get("CREATURE_TURN"), "sweep")

    def test_setup_respects_the_game_password_limit(self):
        statuses = []
        email = "player@example.org"

        def submit(url):
            target = urllib.parse.urlsplit(url)
            for length in (17, 16):
                conn = http.client.HTTPConnection(target.hostname, target.port, timeout=3)
                body = urllib.parse.urlencode({"email": email, "password": "a" * length})
                conn.request("POST", target.path, body, {"Origin": "http://" + target.netloc})
                response = conn.getresponse()
                response.read()
                conn.close()
                statuses.append(response.status)
                if response.status == 200:
                    return

        def browse(url):
            self.browser = threading.Thread(target=submit, args=(url,))
            self.browser.start()

        login = worker.account.credentials(browse)
        self.browser.join()
        self.assertEqual(statuses, [400, 200])
        self.assertEqual(login, (email, "a" * 16))

    def test_upgrade_drops_only_the_copied_cache_before_migration(self):
        with tempfile.TemporaryDirectory() as tmp:
            previous, dest = Path(tmp) / "old", Path(tmp) / "new"
            for name in ("personal", "disposable"):
                source = previous / name
                (source / "db").mkdir(parents=True)
                (source / "db/PG_VERSION").write_text("16")
                (source / "data/.cache").mkdir(parents=True)
                (source / "data/.cache/stale.etf").write_text("old")
                (source / "data/manifest.json").write_text("old")
                (source / "client.txt").write_text(str(previous / "Client64"))
            (previous / "disposable/disposable").touch()

            def extract(folder, world):
                self.assertEqual(folder, previous / "Client64")
                self.assertEqual(world.parent, dest)
                (world / "data/manifest.json").write_text("updated")
                (world / "data/ItemColorSet.json").write_text("{}")

            def check(world):
                self.assertFalse((world / "data/.cache").exists(), "stale cache copied")
                self.assertEqual((world / "data/manifest.json").read_text(), "updated")
                return {}

            with patch.object(worker.client, "check"), patch.object(worker.client, "extract", extract), \
                    patch.object(worker, "environment", check), patch.object(worker, "database"), \
                    patch.object(worker, "release") as release:
                worker.upgrade(dest, previous)
                self.assertEqual(release.call_count, 4)
            for name in ("personal", "disposable"):
                self.assertEqual((previous / name / "data/manifest.json").read_text(), "old")
                self.assertEqual((previous / name / "data/.cache/stale.etf").read_text(), "old")

    def test_copy_requires_stopped_compatible_database(self):
        with tempfile.TemporaryDirectory() as tmp:
            source, dest = Path(tmp) / "personal", Path(tmp) / "new"
            db = source / "db"
            db.mkdir(parents=True)
            major = db / "PG_VERSION"
            major.write_text("15")
            with self.assertRaisesRegex(RuntimeError, "version"):
                worker.copy_stopped_world(source, dest)
            major.write_text("16")
            pid = db / "postmaster.pid"
            pid.touch()
            with self.assertRaisesRegex(RuntimeError, "still in use"):
                worker.copy_stopped_world(source, dest)
            self.assertFalse(dest.exists())
            pid.unlink()
            worker.copy_stopped_world(source, dest)
            (dest / "db/PG_VERSION").write_text("changed")
            self.assertEqual(major.read_text(), "16")


    def test_isolated_recovery_points(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ("personal", "disposable"):
                db = root / name / "db"
                db.mkdir(parents=True)
                (db / "PG_VERSION").write_text("16")
                (db / "marker").write_text(name)
            (root / "disposable/disposable").touch()
            worker.checkpoint(root, "snapshot", 1)
            marker = root / "disposable/db/marker"
            marker.write_text("changed")
            worker.checkpoint(root, "reset", 1)
            self.assertEqual(marker.read_text(), "disposable")
            personal = root / "personal/db/marker"
            self.assertEqual(personal.read_text(), "personal")
            with self.assertRaises(FileNotFoundError):
                worker.checkpoint(root, "restore", 1)
            worker.checkpoint(root, "backup", 2)
            personal.write_text("new")
            worker.checkpoint(root, "restore", 2)
            self.assertEqual(personal.read_text(), "personal")
            self.assertEqual((root / "backups/3/db/marker").read_text(), "new")
            self.assertEqual(marker.read_text(), "disposable")

if __name__ == "__main__":
    unittest.main()
