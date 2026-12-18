#!/usr/bin/env python3
"""Checks that an update feed offers exactly this DMG, in a way installed apps accept.

    check-feed.py <appcast.xml> <QuickConvert.dmg> <version> [the feed that's live now]

Checks the version, address, size, and the signature against the public key in Info.plist,
as Sparkle does before it installs an update. With the live feed, the build number must be
higher than the one there. Needs OpenSSL 3 (macOS's own openssl can't check this signature).
"""
import base64
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
URL = "https://github.com/JasperEppink/quickconvert/releases/latest/download/QuickConvert.dmg"
# What comes before the 32 bytes of an Ed25519 public key in a key file (RFC 8410).
KEY_HEADER = bytes.fromhex("302a300506032b6570032100")


def newest(feed):
    items = ET.parse(feed).getroot().findall("channel/item")
    if not items:
        sys.exit(f"✗ {feed} offers nothing")
    return max(items, key=lambda item: int(item.findtext(f"{SPARKLE}version")))


def expect(what, found, wanted):
    if found != wanted:
        sys.exit(f"✗ {what} in the feed is {found}, not {wanted}")


feed, dmg, version = sys.argv[1:4]
item = newest(feed)
build = int(item.findtext(f"{SPARKLE}version"))
enclosure = item.find("enclosure")
expect("The version", item.findtext(f"{SPARKLE}shortVersionString"), version)
expect("The address", enclosure.get("url"), URL)
expect("The size", int(enclosure.get("length")), pathlib.Path(dmg).stat().st_size)

signature = enclosure.get(f"{SPARKLE}edSignature")
if not signature:
    sys.exit("✗ The update in the feed isn't signed")
info = plistlib.loads((pathlib.Path(__file__).resolve().parent / "Info.plist").read_bytes())
with tempfile.TemporaryDirectory() as folder:
    key, sig = pathlib.Path(folder, "key.der"), pathlib.Path(folder, "signature")
    key.write_bytes(KEY_HEADER + base64.b64decode(info["SUPublicEDKey"]))
    sig.write_bytes(base64.b64decode(signature))
    check = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-keyform", "DER", "-inkey", key,
                            "-rawin", "-in", dmg, "-sigfile", sig], capture_output=True, text=True)
if check.returncode:
    sys.exit("✗ The signature doesn't fit this DMG and the app's public key (SUPublicEDKey): "
             f"installed apps would refuse the update\n  {(check.stdout + check.stderr).strip()}")

if len(sys.argv) > 4:
    live = int(newest(sys.argv[4]).findtext(f"{SPARKLE}version"))
    if build <= live:
        sys.exit(f"✗ Build {build} isn't higher than build {live}, which the live feed already offers")
print(f"✓ The feed offers {version} (build {build}), signed for this DMG")
