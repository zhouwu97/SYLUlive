import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


path = Path(__file__).parents[1] / "check_change_size.py"
spec = importlib.util.spec_from_file_location("change_size", path)
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


class SizeCheckTest(unittest.TestCase):
    def test_dio_request_delta(self):
        get = "dio.get('/a');\n"
        post = "await widget.dio\n    .post<Map<String, dynamic>>('/b');\n"
        cases = [
            ("screens/nested/page.dart", get + "// old\n", get + post, 1),
            ("widgets/tile.dart", get + post, get, 0),
            ("screens/move.dart", get + "refresh();\n", "refresh();\ndio\n.get('/a');", 0),
            ("screens/new.dart", None, "_dio.put('/a'); auth.dio.patch('/b');", 2),
            ("widgets/new.dart", None, "Dio().delete('/a'); getSharedDio().request('/b');", 2),
            ("widgets/file.dart", "Dio client;\n// old\n", "Dio client; client.download(url, dest);", 1),
            ("screens/alias.dart", None, "final api = auth.dio; api.get('/a');", 1),
            ("screens/local.dart", "", "// dio.get(url)\nfile.delete(); print('dio.put(url)');", 0),
            ("features/feed/page.dart", "", get, 0),
            ("services/feed.dart", None, post, 0),
        ]
        for name, before, after, delta in cases:
            with self.subTest(name=name), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                script = root / "scripts" / path.name
                script.parent.mkdir()
                script.write_bytes(path.read_bytes())
                source = root / "client/lib" / name
                source.parent.mkdir(parents=True)
                check.git("init", "-q", tmp)
                if before is not None:
                    source.write_text(before, encoding="utf-8")
                check.git("-C", tmp, "-c", "core.autocrlf=false", "add", ".")
                base = check.git("-C", tmp, "write-tree").strip().decode()
                source.write_text(after, encoding="utf-8")
                result = subprocess.run(
                    [sys.executable, "-X", "utf8", script, "--base", base],
                    capture_output=True, encoding="utf-8",
                )
                self.assertEqual(result.returncode, int(delta > 0), result.stderr)
                if delta:
                    self.assertIn("client/lib/" + name, result.stdout)
                    self.assertIn(f"净增 {delta}", result.stdout)
                    self.assertIn("repository", result.stdout)

    def test_growth_and_new_assets_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            previous = Path.cwd()
            try:
                os.chdir(tmp)
                check.git("init", "-q")
                screens = Path("client/lib/screens")
                screens.mkdir(parents=True)
                for name in ("拆分 前", "reduce", "grow", "deleted"):
                    (screens / f"{name}.dart").write_bytes(b"//\n" * 1300)
                check.git("-c", "core.autocrlf=false", "add", ".")
                base = check.git("write-tree").strip().decode()
                (screens / "拆分 前.dart").rename(screens / "拆分 后.dart")
                (screens / "deleted.dart").unlink()
                (screens / "reduce.dart").write_bytes(b"//\n" * 1299)
                (screens / "grow.dart").write_bytes(b"//\n" * 1301)
                # 新文件与被删除的文件内容不同，避免 Git 将它们识别为移动。
                (screens / "staged.dart").write_bytes(b"// added\n" * 1201)
                (screens / "below.dart").write_bytes(b"//\n" * 1200)
                check.git("-c", "core.autocrlf=false", "add", ".")
                (screens / "new.dart").write_bytes(b"//\n" * 1200 + b"end")
                with Path("big file.bin").open("wb") as file:
                    file.truncate(check.LARGE_FILE + 1)
                self.assertCountEqual(
                    [(name, level) for name, level, _ in check.findings(base)],
                    [
                        ("client/lib/screens/grow.dart", "warning"),
                        ("client/lib/screens/staged.dart", "warning"),
                        ("client/lib/screens/new.dart", "warning"),
                        ("big file.bin", "warning"),
                    ],
                )
            finally:
                os.chdir(previous)


if __name__ == "__main__":
    unittest.main()
