#!/usr/bin/env python3
"""Prepare a fresh clone of the Android app for building.

Downloads the pinned hiddify-core AAR named in assets/cores/manifest.json,
verifies its SHA-256, installs it into android/app/libs/, and bootstraps the
Gradle wrapper (gradlew/gradlew.bat/gradle-wrapper.jar) from a throwaway
`flutter create` scaffold when those files are missing.

Usage: python3 Fetch-Core.py [--check]
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

ROOT = os.path.dirname(os.path.abspath(__file__))

def core_entry():
    with open(os.path.join(ROOT, "assets", "cores", "manifest.json"),
              encoding="utf-8") as fh:
        manifest = json.load(fh)
    return next(c for c in manifest["cores"] if c["id"] == "hiddify")

def fetch_core(core):
    libs = os.path.join(ROOT, "android", "app", "libs")
    target = os.path.join(libs, core["binary"])
    if os.path.isfile(target) and os.path.getsize(target) > 0:
        print(f"Core already present: {target}")
        return
    os.makedirs(libs, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        archive = os.path.join(tmp, "hiddify-lib-android.tar.gz")
        req = urllib.request.Request(core["url"],
                                     headers={"User-Agent": "Umbrella-Fetch"})
        print(f"Downloading hiddify-core {core['version']} ...")
        with urllib.request.urlopen(req, timeout=180) as resp, \
                open(archive, "wb") as out:
            shutil.copyfileobj(resp, out)
        digest = hashlib.sha256()
        with open(archive, "rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                digest.update(chunk)
        if digest.hexdigest().lower() != core["sha256"].lower():
            raise SystemExit("hiddify core SHA-256 mismatch; refusing to install")
        extract_dir = os.path.join(tmp, "extract")
        os.makedirs(extract_dir)
        with tarfile.open(archive, "r:gz") as tf:
            tf.extractall(extract_dir, filter="data")
        aars = [os.path.join(base, name)
                for base, _dirs, files in os.walk(extract_dir)
                for name in files if name.endswith(".aar")]
        if len(aars) != 1:
            raise SystemExit(f"Expected exactly one .aar, found {len(aars)}")
        shutil.copy2(aars[0], target)
    print(f"Installed verified core: {target}")

def bootstrap_wrapper():
    android = os.path.join(ROOT, "android")
    needed = [os.path.join(android, "gradlew"),
              os.path.join(android, "gradlew.bat"),
              os.path.join(android, "gradle", "wrapper",
                           "gradle-wrapper.jar")]
    if all(os.path.isfile(p) for p in needed):
        print("Gradle wrapper already present.")
        return
    flutter = shutil.which("flutter")
    if not flutter:
        raise SystemExit(
            "Gradle wrapper is missing and flutter is not on PATH. Install "
            "Flutter, then re-run: python3 Fetch-Core.py")
    with tempfile.TemporaryDirectory() as tmp:
        scaffold = os.path.join(tmp, "scaffold")
        subprocess.run(
            [flutter, "create", "--platforms=android",
             "--project-name", "umbrella_vpn", scaffold],
            check=True, capture_output=True, text=True)
        os.makedirs(os.path.dirname(needed[2]), exist_ok=True)
        shutil.copy2(os.path.join(scaffold, "android", "gradlew"), needed[0])
        shutil.copy2(os.path.join(scaffold, "android", "gradlew.bat"),
                     needed[1])
        shutil.copy2(os.path.join(scaffold, "android", "gradle", "wrapper",
                                  "gradle-wrapper.jar"), needed[2])
    os.chmod(needed[0], 0o755)
    print("Gradle wrapper bootstrapped from the Flutter scaffold. "
          "Commit gradlew, gradlew.bat and gradle-wrapper.jar so fresh "
          "clones build without this step.")

def main():
    core = core_entry()
    if "--check" in sys.argv:
        libs = os.path.join(ROOT, "android", "app", "libs", core["binary"])
        wrapper = os.path.join(ROOT, "android", "gradlew")
        print(f"core {core['version']}: "
              f"{'present' if os.path.isfile(libs) else 'MISSING'}")
        print(f"gradle wrapper: "
              f"{'present' if os.path.isfile(wrapper) else 'MISSING'}")
        return 0 if os.path.isfile(libs) and os.path.isfile(wrapper) else 1
    fetch_core(core)
    bootstrap_wrapper()
    print("Ready. Next: flutter pub get && flutter build apk --release "
          "(release needs android/key.properties; see build.gradle).")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
