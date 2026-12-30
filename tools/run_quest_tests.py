"""Run headless ZATQ suites in an isolated copy with a verified user directory."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SUITES = {
    "services": r"Services: [1-9]\d* checks, 0 failures",
    "story_startup": r"Story startup: [1-9]\d* checks, 0 failures",
    "smoke": r"PASS: [1-9]\d* runtime checks",
    "save_recovery": r"Save recovery: [1-9]\d* checks, 0 failures",
    "apartment_keys": r"Apartment keys: [1-9]\d* checks, 0 failures",
    "apartment_preview": r"Apartment preview: [1-9]\d* checks, 0 failures",
}


def run(engine, directory, env, log, *args):
    with log.open("wb") as stream:
        result = subprocess.run(
            [engine, "--headless", "--path", directory, *args], env=env, cwd=directory,
            stdout=stream, stderr=subprocess.STDOUT, timeout=600,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    output = log.read_text(encoding="utf-8", errors="replace")
    print(f"{log.stem} exit={result.returncode} {log}", flush=True)
    for line in output.splitlines():
        if "leaked" in line.lower():
            print(line)
    if result.returncode or "ERROR:" in output or "Godot Engine v4.8." not in output:
        raise RuntimeError(f"Godot failed or wrong version. See {log}")
    return output


def ignore(directory, names):
    skipped = shutil.ignore_patterns(".git", ".godot", "__pycache__", "*.keystore", "*.jks",
                                     "google-services.json", "export_credentials.cfg", "*.translation")(directory, names)
    if Path(directory) == ROOT:
        skipped.update({"android", "build"})
    return skipped


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--suite", action="append", required=True, choices=SUITES)
    args = parser.parse_args()
    engine = args.godot.resolve(strict=True)
    (ROOT / "build").mkdir(exist_ok=True)
    logs = Path(tempfile.mkdtemp(prefix="checks-", dir=ROOT / "build"))
    print(logs, flush=True)
    with tempfile.TemporaryDirectory(prefix="zatq-") as temp:
        base = Path(temp).resolve()
        game, probe = base / "game", base / "probe"
        probe.mkdir()
        shutil.copytree(ROOT, game, ignore=ignore)
        project = game / "project.godot"
        original = project.read_text(encoding="utf-8")
        app = original.split("[application]", 1)[1].split("\n[", 1)[0]
        if "config/custom_user_dir" in app or "config/use_custom_user_dir" in app:
            raise RuntimeError("Review custom user directory settings")
        env = dict(os.environ, HANGMAN_SUPABASE_NETWORK_DISABLED="1")
        for key in ("APPDATA", "LOCALAPPDATA", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "HOME"):
            (base / key).mkdir()
            env[key] = str(base / key)
        (probe / "probe.gd").write_text(
            'extends SceneTree\nfunc _initialize():\n\tprint("PROFILE=", OS.get_user_data_dir())\n\tquit()\n',
            encoding="utf-8")
        for index, suite in enumerate(dict.fromkeys(args.suite)):
            settings = f'[application]\nconfig/use_custom_user_dir=true\nconfig/custom_user_dir_name="{base.name}-{suite}"'
            (probe / "project.godot").write_text("config_version=5\n" + settings + app, encoding="utf-8")
            project.write_text(original.replace("[application]", settings), encoding="utf-8")
            output = run(engine, probe, env, logs / f"probe-{suite}.log", "--script", "probe.gd")
            path = Path(next(line[8:] for line in output.splitlines() if line.startswith("PROFILE="))).resolve()
            if base not in path.parents or path.name != f"{base.name}-{suite}" or list(path.glob("*.json")):
                raise RuntimeError(f"Unverified test profile {path}")
            if not index:
                run(engine, game, env, logs / "import.log", "--editor", "--import")
            log = logs / f"{suite}.log"
            output = run(engine, game, env, log, "--script", f"tools/{suite}_test.gd", "--quit-after", "3600")
            report = re.search(SUITES[suite], output)
            if not report:
                raise RuntimeError(f"Missing success report in {log}")
            print(report.group(), flush=True)


if __name__ == "__main__":
    main()
