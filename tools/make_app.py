"""Builds HOTKEY.app and installs it, or brings the installed one up to date.

Run: python3 tools/make_app.py [--folder ~/Applications] [--with-save]

Updating keeps what has been played. Delete the app first and the new one starts
from nothing; --with-save then hands it the save of `./play` to begin with.

Needs the Rive CLI and Xcode's command line tools. The app carries its own copy
of the Rive engine, for Apple silicon, and is for this Mac: it is not notarised,
so another one would refuse to open it.
"""
import argparse
import fcntl
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PARTS = ROOT / "tools" / "app"
DATA = Path.home() / "Library/Application Support/HOTKEY"
# What plays the game; the rest of the project is for making it.
# The game's own icon in the Dock, not Rive's.
WINDOW = """
window:
  icon:
    artboard: Dock Icon
"""
GAME = ["rive.yaml", "scene.rml", "keys.wgsl", "fonts", "sfx"]


def run(*command):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"{command[0]} failed:\n{done.stdout}{done.stderr}")
    return done.stdout + done.stderr


def engine():
    """The CLI proper: what is on the PATH may be a stand-in that picks a version."""
    front = Path(shutil.which("rive") or Path.home() / ".rive/bin/rive")
    if not front.exists():
        sys.exit("The Rive CLI is not installed.")
    version = re.search(r"\d+\.\d+\.\d+", run(front, "--version"))
    exact = Path.home() / ".rive/versions" / version.group() / "rive" if version else front
    return exact if exact.exists() else front


def is_open(install):
    lock = DATA / install / ".lock"
    if not lock.exists():
        return False
    with open(lock) as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False


def make_icon(out, scratch):
    icons = scratch / "icon.iconset"
    icons.mkdir()
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
            run("sips", "-z", size * scale, size * scale, PARTS / "icon.png", "--out", icons / name)
    run("iconutil", "-c", "icns", icons, "-o", out)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--folder", type=Path, default=Path.home() / "Applications")
    parser.add_argument("--with-save", action="store_true")
    options = parser.parse_args()
    target = options.folder.expanduser().resolve() / "HOTKEY.app"

    rive = engine()
    run(rive, ROOT, "--verify")

    id_file = target / "Contents/Resources/install-id"
    updating = id_file.exists()
    if target.exists() and not updating:
        sys.exit(f"{target} is not an app this made. Move it away first.")
    install = id_file.read_text().strip() if updating else str(uuid.uuid4())
    if updating and is_open(install):
        sys.exit("HOTKEY is open. Close it, then run this again.")
    if options.with_save:
        if updating:
            sys.exit("HOTKEY is installed and has a save of its own; --with-save is for a new install.")
        if not (ROOT / "save/progress.txt").exists():
            sys.exit("There is no save/progress.txt to take along.")

    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".hotkey-", dir=target.parent) as folder:
        scratch = Path(folder)
        app = scratch / "HOTKEY.app"
        macos, resources = app / "Contents/MacOS", app / "Contents/Resources"
        macos.mkdir(parents=True)
        (resources / "game").mkdir(parents=True)

        for name in GAME:
            source = ROOT / name
            (shutil.copytree if source.is_dir() else shutil.copy2)(source, resources / "game" / name)
        for script in ROOT.glob("*.luau"):
            if not script.stem.endswith("_test"):
                shutil.copy2(script, resources / "game")
        own = ROOT / ".vocabulary/packs.luau"
        if own.exists():
            shutil.copy2(own, resources / "game")
        for name in ("dock.rml", "dock.png"):
            shutil.copy2(PARTS / name, resources / "game")
        with open(resources / "game/rive.yaml", "a") as f:
            f.write(WINDOW)
        run(rive, resources / "game", "--verify")  # with what the app adds
        shutil.rmtree(resources / "game/build", ignore_errors=True)
        # Named for what Activity Monitor and the menu bar will say.
        shutil.copy2(rive, macos / "HOTKEY")
        run("xcrun", "--sdk", "macosx", "clang", "-O2", "-Wall", "-Werror", "-mmacosx-version-min=11.0", "-fobjc-arc",
            "-framework", "AppKit", PARTS / "launcher.m", "-o", macos / "launcher")
        make_icon(resources / "HOTKEY.icns", scratch)
        (resources / "install-id").write_text(install + "\n")
        with open(app / "Contents/Info.plist", "wb") as f:
            plistlib.dump({
                "CFBundleName": "HOTKEY",
                "CFBundleDisplayName": "HOTKEY",
                "CFBundleIdentifier": "local.hotkey.game",
                "CFBundleExecutable": "launcher",
                "CFBundleIconFile": "HOTKEY",
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "1.0",
                "CFBundleVersion": "1",
                "LSMinimumSystemVersion": "11.0",
                "LSApplicationCategoryType": "public.app-category.games",
                "NSHighResolutionCapable": True,
            }, f)
        run("codesign", "--force", "--sign", "-", app)
        run("codesign", "--verify", "--strict", app)

        if options.with_save:
            (DATA / install).mkdir(parents=True)
            shutil.copy2(ROOT / "save/progress.txt", DATA / install / "progress.txt")
        old = scratch / "old.app"
        if updating:
            os.rename(target, old)
        os.rename(app, target)
    print(f"{'Updated' if updating else 'Installed'} {target}")


if __name__ == "__main__":
    main()
