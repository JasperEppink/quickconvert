#!/usr/bin/env python3
"""Writes Contents/Resources/Licenses.txt: every piece of other people's software
inside QuickConvert.app, with its licence text, as the licences require when the
app is passed on.

    make-notices.py <QuickConvert.app> <core dir> [ffmpeg it was copied from]

Rust crates come from `cargo tree` (what qc is actually built from) and their
licence files from Cargo's download cache. ffmpeg and its libraries come from the
app's Frameworks folder; their licences from the Homebrew kegs they were copied from.
"""
import hashlib
import json
import pathlib
import re
import subprocess
import sys

app = pathlib.Path(sys.argv[1])
core = pathlib.Path(sys.argv[2])
LICENSE_FILE = re.compile(r"^(licen[cs]e|copying|notice|unlicense)([-_.].*)?$", re.I)
HOMEBREW = pathlib.Path("/opt/homebrew/opt")

texts = {}  # normalised text hash -> (text, [who uses it])


def add_text(path, who):
    try:
        text = path.read_text(errors="replace").strip()
    except OSError:
        return
    key = hashlib.sha1(" ".join(text.split()).encode()).hexdigest()
    texts.setdefault(key, (text, []))[1].append(who)


def license_files(folder):
    if not folder.is_dir():
        return []
    return sorted(p for p in folder.iterdir() if p.is_file() and LICENSE_FILE.match(p.name))


# --- ffmpeg and the libraries it brings ------------------------------------------
ffmpeg_lines = []
# The copy in the app is not signed yet while this runs (macOS would stop it): ask the original.
ffmpeg = pathlib.Path(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else app / "Contents/MacOS/ffmpeg"
if (app / "Contents/MacOS/ffmpeg").exists():
    version = subprocess.run([ffmpeg, "-hide_banner", "-version"], capture_output=True, text=True).stdout
    if "configuration:" not in version:
        sys.exit(f"make-notices: {ffmpeg} -version said nothing; its licence can't be determined")
    first = version.splitlines()[0] if version else "ffmpeg"
    config = next((l for l in version.splitlines() if l.startswith("configuration:")), "")
    gpl = "--enable-gpl" in config
    v3 = "--enable-version3" in config
    licence = ("GPL-3.0-or-later" if v3 else "GPL-2.0-or-later") if gpl else ("LGPL-3.0-or-later" if v3 else "LGPL-2.1-or-later")
    number = first.split()[2] if len(first.split()) > 2 else ""
    ffmpeg_lines += [
        f"{first.split(' Copyright')[0]}",
        f"  License: {licence}",
        f"  Source: https://ffmpeg.org/releases/ffmpeg-{number}.tar.xz" if re.match(r"^\d", number) else "  Source: https://ffmpeg.org/download.html",
        f"  Built with: {config.removeprefix('configuration:').strip()}",
        "",
    ]
    keg = HOMEBREW / "ffmpeg"
    wanted = {
        "GPL-3.0-or-later": "COPYING.GPLv3", "GPL-2.0-or-later": "COPYING.GPLv2",
        "LGPL-3.0-or-later": "COPYING.LGPLv3", "LGPL-2.1-or-later": "COPYING.LGPLv2.1",
    }[licence]
    own = pathlib.Path(__file__).resolve().parent.parent / "build/ffmpeg"  # Support/build-ffmpeg.sh
    for candidate in [own / wanted, keg / wanted]:
        if candidate.exists():
            add_text(candidate, "ffmpeg")
            break

    # Licences as Homebrew declares them for each formula.
    declared_by = {}
    try:
        info = subprocess.run(["brew", "info", "--json=v2", "--installed"], capture_output=True, text=True).stdout
        declared_by = {f["name"]: f.get("license") or "" for f in json.loads(info)["formulae"]}
    except (OSError, ValueError, KeyError):
        pass
    for lib in sorted((app / "Contents/Frameworks").glob("*.dylib")):
        name = lib.name
        if re.match(r"lib(av|sw|postproc)", name):
            continue  # part of ffmpeg itself
        kegs = [k for k in HOMEBREW.iterdir() if (k / "lib" / name).exists()]
        if not kegs:
            ffmpeg_lines.append(f"{name}: origin unknown")
            continue
        keg = kegs[0]
        declared = declared_by.get(keg.name, "")
        version = keg.resolve().name
        ffmpeg_lines.append(f"{name}: {keg.name} {version}, {declared or 'see license text'}")
        for f in license_files(keg):
            add_text(f, f"{keg.name} {version}")

# --- Sparkle (updates) -------------------------------------------------------------
sparkle_lines = []
sparkle = app / "Contents/Frameworks/Sparkle.framework"
if sparkle.exists():
    version = ""
    try:
        import plistlib
        info = plistlib.loads((sparkle / "Resources/Info.plist").read_bytes())
        version = info.get("CFBundleShortVersionString", "")
    except (OSError, ValueError):
        pass
    sparkle_lines = [f"Sparkle {version}  (MIT, with parts under their own licenses)  https://sparkle-project.org", ""]
    licence = pathlib.Path(__file__).resolve().parent.parent / "build/Sparkle/LICENSE"
    if not licence.exists():
        sys.exit("make-notices: Sparkle is in the app, but build/Sparkle/LICENSE is missing")
    add_text(licence, f"Sparkle {version}")

# --- Rust crates in qc ----------------------------------------------------------
host = next(l.split()[1] for l in subprocess.run(["rustc", "-vV"], capture_output=True, text=True).stdout.splitlines()
            if l.startswith("host:"))
tree = subprocess.run(
    ["cargo", "tree", "-e", "normal", "-p", "qc", "--target", host, "--prefix", "none", "-f", "{p}|{l}|{r}"],
    cwd=core, capture_output=True, text=True, check=True,
).stdout
registry = list((pathlib.Path.home() / ".cargo/registry/src").glob("*"))
crates = {}
for line in tree.splitlines():
    package, licence, repo = (line.replace(" (*)", "").split("|") + ["", ""])[:3]
    name, _, version = package.partition(" v")
    if name in ("qc", "qc-engine") or not version:
        continue
    crates[(name, version.split()[0])] = (licence, repo)

crate_lines = []
without_files = []
for (name, version), (licence, repo) in sorted(crates.items()):
    crate_lines.append(f"{name} {version}  ({licence or 'no license given'})  {repo}".rstrip())
    files = [f for r in registry for f in license_files(r / f"{name}-{version}")]
    for f in files:
        add_text(f, f"{name} {version}")
    if not files:
        without_files.append(f"{name} {version} ({licence})")

# --- Write ------------------------------------------------------------------------
out = [
    "QuickConvert: software by others in this app",
    "=" * 47,
    "",
    "QuickConvert is made with open-source software. Below is what's inside, under",
    "which license, and after that the full license texts.",
    "",
]
if ffmpeg_lines:
    out += ["1. ffmpeg and its libraries (audio and video)", "-" * 47, ""] + ffmpeg_lines + [""]
if sparkle_lines:
    out += [f"{2 if ffmpeg_lines else 1}. Sparkle (automatic updates)", "-" * 47, ""] + sparkle_lines
out += [f"{1 + bool(ffmpeg_lines) + bool(sparkle_lines)}. Parts of the engine (Rust)", "-" * 47, ""] + crate_lines + [""]
if without_files:
    out += ["These packages have no license file of their own; their license is after them, and",
            "its standard text is below with another package:", ""] + without_files + [""]
out += ["", "License texts", "=" * 47, ""]
for text, who in texts.values():
    users = sorted(set(who))
    shown = ", ".join(users[:12]) + (f" and {len(users) - 12} more" if len(users) > 12 else "")
    out += ["-" * 78, f"Used by: {shown}", "-" * 78, "", text, "", ""]

target = app / "Contents/Resources/Licenses.txt"
target.write_text("\n".join(out))
print(f"licenses: {len(crates)} Rust packages, {len(texts)} texts, {target.stat().st_size // 1024} kB")
