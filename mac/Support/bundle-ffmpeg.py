#!/usr/bin/env python3
"""Copies ffmpeg and ffprobe, with every library they need, into QuickConvert.app.

    bundle-ffmpeg.py <QuickConvert.app> [ffmpeg]

- ffmpeg and ffprobe go next to qc (Contents/MacOS), where qc looks first;
- their libraries go to Contents/Frameworks;
- every reference to a library is rewritten to point inside the app, so it also
  runs on a Mac without Homebrew;
- fails if any reference outside the app and macOS itself remains.

Signing happens afterwards, in build.sh (install_name_tool invalidates signatures).
"""
import os
import shutil
import subprocess
import sys

SYSTEM = ("/usr/lib/", "/System/")


def refs(path):
    out = subprocess.run(["otool", "-L", path], capture_output=True, text=True, check=True).stdout
    return [line.strip().split(" ")[0] for line in out.splitlines()[1:]]


def closure(binaries):
    """Every non-system library the binaries load, directly or indirectly."""
    found, todo = {}, list(binaries)
    while todo:
        real = os.path.realpath(todo.pop())
        if real in found:
            continue
        found[real] = refs(real)
        for ref in found[real]:
            if ref.startswith("@"):
                sys.exit(f"unexpected relative reference {ref} in {real}")
            if not ref.startswith(SYSTEM):
                todo.append(ref)
    return found


def main():
    app = sys.argv[1]
    ffmpeg = sys.argv[2] if len(sys.argv) > 2 else shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
    ffprobe = os.path.join(os.path.dirname(ffmpeg), "ffprobe")
    macos = os.path.join(app, "Contents", "MacOS")
    frameworks = os.path.join(app, "Contents", "Frameworks")
    os.makedirs(frameworks, exist_ok=True)

    found = closure([ffmpeg, ffprobe])
    binaries = {os.path.realpath(ffmpeg): "ffmpeg", os.path.realpath(ffprobe): "ffprobe"}

    # Where each file goes in the app.
    target = {}
    for real in found:
        name = binaries.get(real, os.path.basename(real))
        target[real] = os.path.join(macos if real in binaries else frameworks, name)
        shutil.copy2(real, target[real])
        os.chmod(target[real], 0o755)

    # Each reference as written in a file → the library's name inside the app.
    def name_of(ref):
        return os.path.basename(target[os.path.realpath(ref)])

    for real, file_refs in found.items():
        dest = target[real]
        is_binary = real in binaries
        args = ["install_name_tool"]
        if not is_binary:
            args += ["-id", f"@executable_path/../Frameworks/{os.path.basename(dest)}"]
        for ref in file_refs:
            if ref.startswith(SYSTEM) or os.path.realpath(ref) == real:
                continue
            new = f"@executable_path/../Frameworks/{name_of(ref)}" if is_binary else f"@loader_path/{name_of(ref)}"
            args += ["-change", ref, new]
        subprocess.run(args + [dest], check=True, capture_output=True)

    # Nothing may still point outside the app or macOS.
    for dest in target.values():
        for ref in refs(dest):
            if not (ref.startswith(SYSTEM) or ref.startswith("@executable_path/") or ref.startswith("@loader_path/")):
                sys.exit(f"{dest} still loads {ref}")

    size = sum(os.path.getsize(p) for p in target.values())
    print(f"ffmpeg: {len(target)} files, {size / 1e6:.0f} MB")


if __name__ == "__main__":
    main()
