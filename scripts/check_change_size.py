"""Report unusually large additions and growing source files in a Git diff."""

import argparse
import os
from pathlib import Path
import subprocess

LARGE_FILE = 10 * 1024 * 1024


def line_limit(path):
    if path == "server/cmd/main.go":
        return 500
    if path.endswith(".go") and not path.endswith("_test.go"):
        if path.startswith("server/internal/handlers/"):
            return 1000
        if path.startswith("server/internal/services/"):
            return 1200
    if path.endswith(".dart") and not path.endswith((".g.dart", ".freezed.dart")):
        if path.startswith("client/lib/screens/"):
            return 1200
        if path.startswith("client/lib/providers/"):
            return 1000
        if path.startswith("client/lib/widgets/"):
            return 600
    return None


def git(*args, input_data=None):
    return subprocess.check_output(["git", *args], input=input_data)


def ci_base():
    event = os.environ["GITHUB_EVENT_NAME"]
    if event == "pull_request":
        return git("merge-base", "HEAD", os.environ["PR_BASE_SHA"]).strip().decode()
    before = os.environ.get("EVENT_BEFORE", "")
    if event == "push" and before.strip("0"):
        ancestor = subprocess.run(["git", "merge-base", "--is-ancestor", before, "HEAD"])
        if ancestor.returncode == 0:
            return before
    # 新分支从默认分支的分叉点开始。仓库首个提交使用空树。
    default = os.environ.get("DEFAULT_BRANCH")
    if default:
        base = subprocess.run(
            ["git", "merge-base", "HEAD", f"origin/{default}"], stdout=subprocess.PIPE
        )
        if base.returncode == 0 and base.stdout != git("rev-parse", "HEAD"):
            return base.stdout.strip().decode()
    parents = git("rev-list", "--parents", "-1", "HEAD").split()
    if len(parents) > 1:
        return parents[1].decode()
    return git("hash-object", "-t", "tree", "--stdin", input_data=b"").strip().decode()


def changes(base):
    # 新文件在本地还没有 Git 统计值，直接读取工作区。按 NUL 拆分以保留特殊文件名。
    added = git("diff", "--name-only", "--diff-filter=A", "-z", "-M", base, "--")
    untracked = git("ls-files", "--others", "--exclude-standard", "-z")
    for name in (added + untracked).split(b"\0")[:-1]:
        yield os.fsdecode(name), None

    stats = git("diff", "--numstat", "--diff-filter=MR", "-z", "-M", base, "--")
    entries = iter(stats.split(b"\0")[:-1])
    for item in entries:
        plus, minus, name = item.split(b"\t", 2)
        if not name:
            next(entries)  # 重命名时先列出原路径，再列出新路径。
            name = next(entries)
        if plus != b"-" and int(plus) > int(minus):
            yield os.fsdecode(name), int(plus) - int(minus)


def findings(base):
    for name, growth in changes(base):
        path = Path(name)
        if path.is_symlink() or not path.is_file():
            continue
        size = path.stat().st_size
        if growth is None and size > LARGE_FILE:
            yield name, f"新增文件 {size / 1024**2:.1f} MiB，请检查用途和现有资源。"
        limit = line_limit(name)
        if limit:
            with path.open("rb") as source:
                lines = sum(1 for _ in source)
            if lines > limit:
                increase = lines if growth is None else growth
                yield name, f"{lines} 行，增加 {increase} 行，超过 {limit} 行提醒值。请评估职责边界。"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="HEAD", help="local base commit (default HEAD)")
    parser.add_argument(
        "--ci", action="store_true", help="use GitHub event and emit annotations"
    )
    args = parser.parse_args()
    os.chdir(Path(__file__).resolve().parents[1])
    base = ci_base() if args.ci else args.base
    count = 0
    for name, message in findings(base):
        count += 1
        if args.ci:
            escaped = (
                name.replace("%", "%25")
                .replace("\r", "%0D")
                .replace("\n", "%0A")
                .replace(":", "%3A")
                .replace(",", "%2C")
            )
            print(f"::warning file={escaped}::{message}")
        else:
            print(f"{name!r}  {message}")
    print(f"相对 {base} 共 {count} 条文件体积提醒。")


if __name__ == "__main__":
    main()
