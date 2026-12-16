import importlib.util
import os
from pathlib import Path
import tempfile
import unittest


path = Path(__file__).parents[1] / "check_change_size.py"
spec = importlib.util.spec_from_file_location("change_size", path)
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


class SizeCheckTest(unittest.TestCase):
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
                    [name for name, _ in check.findings(base)],
                    [
                        "client/lib/screens/grow.dart",
                        "client/lib/screens/staged.dart",
                        "client/lib/screens/new.dart",
                        "big file.bin",
                    ],
                )
            finally:
                os.chdir(previous)


if __name__ == "__main__":
    unittest.main()
