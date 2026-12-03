"""Verify the local Android artifact, asset inventory, plugin graph and original launcher icons."""
from pathlib import Path
from zipfile import ZipFile
import filecmp
import json
import sys

app = Path(__file__).resolve().parents[1]
client = app.parents[1] / "client"
apk = Path(sys.argv[1]) if len(sys.argv) > 1 else app / "build/app/outputs/flutter-apk/app-release.apk"
forbidden = (
    b"jpush_flutter", b"cn/jpush", b"cn.jpush", b"libjcore", b"libjpush",
    b"tflite_flutter", b"libtensorflowlite", b"org/tensorflow/lite",
    b"mobile_scanner", b"dev/steenbakker/mobile_scanner", b"libbarhopper",
    b"graduate_captcha_digit", b"notosanscjksc-regular", b"jiaowu_dart_poc",
)
def check(content, name):
    data = content.lower()
    for word in forbidden:
        if word in data:
            raise SystemExit(f"Found {word!r} in {name}")

for path in [app / "pubspec.lock", app / ".flutter-plugins-dependencies",
             app / "android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java",
             app / "ios/Runner/GeneratedPluginRegistrant.m"]:
    check(path.read_bytes(), str(path))

source_res = client / "android/app/src/main/res"
dest_res = app / "android/app/src/main/res"
android_icons = sorted(source_res.glob("mipmap*/ic_launcher*")) + [source_res / "drawable/ic_launcher_monochrome.xml"]
for original in android_icons:
    if not filecmp.cmp(original, dest_res / original.relative_to(source_res), shallow=False):
        raise SystemExit(f"Android icon mismatch: {original.name}")
ios_dir = Path("ios/Runner/Assets.xcassets/AppIcon.appiconset")
originals = {p.name for p in (client / ios_dir).iterdir() if p.is_file()}
copies = {p.name for p in (app / ios_dir).iterdir() if p.is_file()}
if originals != copies or any(not filecmp.cmp(client / ios_dir / n, app / ios_dir / n, shallow=False) for n in originals):
    raise SystemExit("iOS AppIcon mismatch")
from xml.etree import ElementTree as ET
def color(directory):
    return next(e.text for p in directory.glob("values/*.xml") for e in ET.parse(p).findall("color") if e.get("name") == "ic_launcher_background")
if color(source_res) != color(dest_res):
    raise SystemExit("Adaptive icon background differs")
with ZipFile(apk) as z:
    names = z.namelist()
    marker = "assets/flutter_assets/"
    actual = {n.removeprefix(marker) for n in names if n.startswith(marker + "assets/")}
    schools = json.loads((app / "assets/schools.json").read_text(encoding="utf-8"))
    source_counts = {
        source: (len(rows), len({s["script"] for s in rows}))
        for source in {s["source"] for s in schools}
        if (rows := [s for s in schools if s["source"] == source])
    }
    if (source_counts != {"warehouse": (310, 299), "nju": (13, 13), "local": (4, 4)}
            or len({s["id"] for s in schools}) != 327
            or len({s["script"] for s in schools}) != 315):
        raise SystemExit("Catalog or adapter coverage differs from pinned and local sources")
    for s in schools:
        if s.get("status") not in {"synthetic", "script", "unsupported"} or (s["status"] == "unsupported" and not s.get("reason")):
            raise SystemExit(f"Missing support state or reason: {s['id']}")
    expected = {
        "assets/schools.json", "assets/adapters/bridge.js", "assets/licenses/icon.txt",
        "assets/licenses/nju-Apache-2.0.txt", "assets/licenses/warehouse-MIT.txt", "assets/licenses/adapter-sources.txt",
        "assets/licenses/AndroidLiquidGlass-Apache-2.0.txt", "assets/licenses/design-systems-MIT.txt", "assets/badges/sylu.png",
        *("assets/adapters/" + s["script"] for s in schools if "script" in s),
    }
    if actual != expected:
        raise SystemExit(f"Asset mismatch: {actual ^ expected}")
    for resource in expected:
        if z.read(marker + resource) != (app / resource).read_bytes():
            raise SystemExit(f"Packed resource differs from current source: {resource}")
    engine_assets = {
        "AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json", "NOTICES.Z",
        "fonts/MaterialIcons-Regular.otf", "shaders/ink_sparkle.frag", "shaders/stretch_effect.frag",
        "shaders/guga_glass.frag", "shaders/guga_switch.frag",
    }
    unexpected = {n.removeprefix(marker) for n in names if n.startswith(marker)} - expected - engine_assets
    if unexpected:
        raise SystemExit(f"Unexpected Flutter assets: {sorted(unexpected)}")
    for n in names:
        check(n.encode(), n)
        if n.endswith((".dex", ".so", ".arsc", ".xml", ".json", ".bin")):
            check(z.read(n), n)
    embedded = {n for n in names if n.startswith(marker)}
    print("APK", apk, apk.stat().st_size, "bytes")
    print("Verified source icon files", len(android_icons), "Android,", len(copies), "iOS; adaptive background", color(dest_res))
    print("App-owned Flutter resources", len(actual), "files,", sum(z.getinfo(marker+n).file_size for n in actual), "bytes")
    print("Embedded Flutter resources", *sorted(embedded), sep="\n")
    print("Native libraries", *sorted(n for n in names if n.endswith(".so")), sep="\n")
    print("Blocked dependencies, registrants, DEX, native libraries, resources and app assets: 0 matches")
    print("Directory",len(schools),"entries;",len({s["script"] for s in schools}),"distinct bundled adapters")

