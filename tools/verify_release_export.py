"""Verify the optimized engine and inspect a ZATQ release resource ZIP or APK."""
import argparse
import csv
import json
import hashlib
from collections import Counter
from prepare_firebase_android import read_android_presets
from pathlib import Path
import struct
import subprocess
import zipfile

from build_godot_android_release import ROOT, ELF_ABIS, verify_installed, digest, validate_elf

ENGINE = ROOT / "android/build/libs/release/godot-lib.template_release.aar"


def require(condition, message):
    if not condition:
        raise ValueError(message)


# ECFG property buffers, as in the Word Trials release verifier.
def project_properties(data):
    require(data[:4] == b"ECFG", "Invalid project.binary")
    pos = 4

    def number():
        nonlocal pos
        value = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        return value

    def block():
        nonlocal pos
        size = number()
        pos += size
        require(pos <= len(data), "Truncated project.binary")
        return data[pos-size:pos]

    props = {}
    for _ in range(number()):
        key = block().decode("utf-8")
        require(key not in props, f"Duplicate property {key}")
        props[key] = block()
    require(pos == len(data), "Unexpected project.binary size")
    return props


def check_art_index(archive, prefix):
    path = prefix + "data/story_art_index.idx"
    require(path in archive.namelist(), "Missing story art index")
    checksum, _, payload = archive.read(path).partition(b"\n")
    require(hashlib.sha256(payload).hexdigest().encode() == checksum, "Corrupt story art index")
    expected = set()
    for source in (ROOT / "data").glob("*.json"):
        name = source.name
        if name != "ui_components.json" and not (name.startswith("episode") and
                name.endswith(("_components.json", "_animations.json"))):
            continue
        if name.endswith(("_text_animations.json", "_ui_animations.json")):
            continue
        member = prefix + "data/" + name
        raw = source.read_bytes()
        require(member in archive.namelist() and archive.read(member) == raw, f"Missing/stale {name}")
        table = json.loads(raw)
        expected.update(table.get("art", table))
    require(expected and json.loads(payload) == sorted(expected), "Stale story art index")


def check_story_bundle(archive, prefix):
    path = prefix + "data/story_compiled.bin"
    require(path in archive.namelist(), "Missing compiled story")
    header, _, payload = archive.read(path).partition(b"\n")
    sources = sorted((ROOT / "data/story_graphs").glob("episode*.json"), key=lambda p: p.name)
    files = {prefix + "data/story_graphs/" + source.name for source in sources}
    actual = {name for name in archive.namelist()
              if name.startswith(prefix + "data/story_graphs/episode") and name.endswith(".json")}
    require(files and files == actual, "Wrong story graph set")
    entries = []
    for source in sources:
        name = prefix + "data/story_graphs/" + source.name
        raw = source.read_bytes()
        require(archive.read(name) == raw, f"Missing/stale {name}")
        entries.append(source.name + ":" + hashlib.sha256(raw).hexdigest())
    fingerprint = hashlib.sha256("\n".join(entries).encode()).hexdigest()
    expected = f"ZATQ1:{fingerprint}:{hashlib.sha256(payload).hexdigest()}"
    require(payload and header == expected.encode(), "Stale or corrupt compiled story")


def check_game(archive, prefix):
    check_story_bundle(archive, prefix)
    check_art_index(archive, prefix)
    files = {path[len(prefix):] for path in archive.namelist() if path.startswith(prefix)}
    forbidden = ("addons/ZatqFirebase/", "config/firebase/", "build/", "android/", "tests/", "tools/", "docs/", "scripts/debug/", "addons/dev-console/",
                 "addons/dialogue_nodes/", "addons/release_guard/", "addons/story_graph/editor.",
                 "addons/story_graph/canvas.", "addons/GodotAndroidYandexAds/source/",
                 "addons/GodotAndroidYandexAds/bin/", "addons/GodotAndroidYandexAds/export_plugin.")
    for name in files:
        require(not name.startswith(forbidden) and not name.endswith(("google-services.json", ".keystore", ".jks", "export_credentials.cfg")),
                f"Unexpected release resource {name}")
    props = project_properties(archive.read(prefix + "project.binary"))
    for key in props:
        require(key not in ("autoload/DebugLogBridge", "autoload/DevConsole", "editor_plugins/enabled")
                and not key.startswith("dev_console/"), f"Development setting {key}")
    for key, path in (("autoload/Quest", "scripts/core/quest_state.gd"),
                      ("autoload/YandexAdsService", "addons/GodotAndroidYandexAds/yandex_ads.gd")):
        require(path.encode() in props.get(key, b""), f"Missing or incorrect {key}")
    for path in ("scripts/core/story_bundle.gd", "scripts/services/game_services.gd", "scripts/ui/privacy_panel.gd",
                 "addons/GodotAndroidYandexAds/store_config.gd", "data/ad_recovery.json",
                 "data/ad_store_profiles.json", "scenes/Main.tscn", "scripts/main.gd", "scripts/core/quest_state.gd",
                 "addons/story_graph/graph.gd", "addons/GodotAndroidYandexAds/yandex_ads.gd"):
        require(path in files or path + ".remap" in files, f"Missing {path}")
    for table in (ROOT / "locales").glob("*.csv"):
        with table.open(encoding="utf-8-sig", newline="") as stream:
            locales = {key for row in csv.DictReader(stream) for key, text in row.items()
                       if key != "key" and text}
        for locale in locales:
            path = f"locales/{table.stem}.{locale}.translation"
            require(path in files, f"Missing {path}")


def configured_ads():
    features = read_android_presets(ROOT)["preset.0"]["custom_features"].strip('"').split(",")
    stores = {"rustore", "google_play"}.intersection(features)
    if "dev" in features:
        return True
    if len(stores) != 1:
        return False
    profile = json.loads((ROOT / "data/ad_store_profiles.json").read_text(encoding="utf-8"))[stores.pop()]
    return any(profile.get(key, "").strip() for key in ("banner_id", "interstitial_id", "rewarded_id"))


def report_size(archive):
    sizes = Counter()
    for entry in archive.infolist():
        path = entry.filename
        group = ("dex" if path.endswith(".dex") else "engine" if path.endswith("/libgodot_android.so")
                 else "native" if path.startswith("lib/") else "assets" if path.startswith("assets/") else "other")
        sizes[group] += entry.compress_size
    total = Path(archive.filename).stat().st_size
    sizes["zip_overhead"] = total - sum(sizes.values())
    print("APK bytes:", json.dumps(dict(sizes, total=total), sort_keys=True))


def check_apk(archive, aapt, ads):
    require(aapt, "APK verification requires --aapt")
    manifest = subprocess.check_output([aapt, "dump", "badging", archive.filename], encoding="utf-8", errors="replace")
    for field in ("package: name='com.trinarr.ZombieApocalypseTheQuest'", "sdkVersion:'24'", "targetSdkVersion:'36'"):
        require(field in manifest, f"Wrong manifest {field}")
    require("application-debuggable" not in manifest, "Debug application")
    tree = subprocess.check_output([aapt, "dump", "xmltree", archive.filename, "AndroidManifest.xml"],
                                   encoding="utf-8", errors="replace")
    require(("org.godotengine.plugin.v2.GodotAndroidYandexAds" in tree) == ads, "Wrong Yandex bridge variant")
    if not ads:
        require("com.yandex.mobile.ads." not in tree and "com.applovin.sdk." not in tree,
                "Ad SDK still present in no-ads manifest")
    for item in ("com.android.vending.BILLING", "com.google.firebase.provider.FirebaseInitProvider",
                 "com.applovin.sdk.AppLovinInitProvider", "io.bidmachine.BidMachineInitProvider",
                 "com.startapp.sdk.adsbase.StartAppInitProvider",
                 "com.yandex.mobile.ads.core.initializer.YandexAdsInitializeProvider"):
        require(f'"{item}"' not in tree, f"Unexpected Android manifest entry {item}")
    lines = tree.splitlines()
    for key, kind in (("com.yandex.mobile.ads.AUTOMATIC_SDK_INITIALIZATION", "0x12"),
                      ("com.my.target.autoInitMode", "0x10")):
        values = [lines[i+1].strip() for i, line in enumerate(lines[:-1]) if f'"{key}"' in line]
        if not ads:
            require(not values, f"Unexpected {key}")
            continue
        require(len(values) == 1 and "android:value" in values[0] and values[0].endswith(f"(type {kind})0x0"),
                f"Expected disabled {key}")
    with zipfile.ZipFile(ENGINE) as engine:
        for abi in ELF_ABIS:
            path = f"{abi}/libgodot_android.so"
            native = archive.read("lib/" + path)
            validate_elf(native, abi)
            require(digest(native) == digest(engine.read("jni/" + path)), f"Unexpected engine for {abi}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--aapt", type=Path)
    parser.add_argument("--ads", choices=("on", "off"), help="Override expected SDK for archived builds")
    args = parser.parse_args()
    verify_installed(ENGINE)
    apk = args.archive.suffix.lower() == ".apk"
    require(apk or args.archive.suffix.lower() == ".zip", "Expected .apk or resource .zip")
    with zipfile.ZipFile(args.archive) as archive:
        check_game(archive, "assets/" if apk else "")
        if apk:
            report_size(archive)
            check_apk(archive, args.aapt, configured_ads() if args.ads is None else args.ads == "on")
    print(f"PASS: {args.archive} ({'resources + Android' if apk else 'resources only'})")


if __name__ == "__main__":
    main()
