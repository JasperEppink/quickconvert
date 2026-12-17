#!/usr/bin/env python3
"""Checks that the source release has the source code of every LGPL part of the app.

    check-sources.py <QuickConvert.app>

The versions come from the app's Licenses.txt, the files from the GitHub release
ffmpeg-<version> (with `gh`). Homebrew's libraries change version by themselves, and the
LGPL asks to offer the source of exactly what's in the app. Extra files in the release
are fine: older versions of the app still need theirs.
"""
import json
import pathlib
import re
import subprocess
import sys

licenses = (pathlib.Path(sys.argv[1]) / "Contents/Resources/Licenses.txt").read_text()
ffmpeg = re.search(r"^ffmpeg version (\S+)$", licenses, re.M)
libraries = re.findall(r"^(lib\S+\.dylib): (.+)$", licenses, re.M)
if not ffmpeg or not libraries:
    sys.exit("✗ Licenses.txt doesn't say which ffmpeg and libraries are in the app")

needed = {f"ffmpeg-{ffmpeg[1]}"}
for file, what in libraries:
    part = re.fullmatch(r"(\S+) (\S+), (.+)", what)
    if not part or part[3] == "see license text":
        sys.exit(f"✗ {file}: no known license ({what})")
    name, version, license = part.groups()
    if "LGPL" in license:
        needed.add(f"{name}-{re.sub(r'_[0-9]+$', '', version)}")  # 4.1_1: Homebrew's second build of 4.1
    elif "GPL" in license:
        sys.exit(f"✗ {file} ({name} {version}) is {license}: it can't be handed out with the app")

tag = f"ffmpeg-{ffmpeg[1]}"
found = subprocess.run(["gh", "release", "view", tag, "--json", "assets,isDraft"], capture_output=True, text=True)
if found.returncode:
    sys.exit(f"✗ No source release {tag}: {found.stderr.strip()}")
release = json.loads(found.stdout)
if release["isDraft"]:
    sys.exit(f"✗ The source release {tag} is still a draft")
files = [asset["name"] for asset in release["assets"]]
missing = sorted(n for n in needed if not any(f.startswith(f"{n}.tar.") for f in files))
if missing:
    sys.exit(f"✗ In the app, but not in the source release {tag}: {', '.join(missing)}\n"
             f"  It has {', '.join(files)}. Add the missing source first (see RELEASE.md).")
print(f"✓ Source release {tag} has {', '.join(sorted(needed))}")
