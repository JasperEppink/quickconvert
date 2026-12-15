# Making a release

For maintainers: how a new version gets from this repository to people's Macs.

- Each release is a GitHub release with **one file, `QuickConvert.dmg`**, so people who
  aren't technical see one download. The README links straight to
  `…/releases/latest/download/QuickConvert.dmg`.
- The update feed is `appcast.xml` in this repository; the app reads it from
  `raw.githubusercontent.com`.
- The source of ffmpeg and of the LGPL libraries it brings (lame and mpg123), which their
  license asks to offer, has a release of its own (`ffmpeg-<version>`).

## Once per Mac

- **Rust, the Command Line Tools and a local signing certificate**: see the
  [contributing guide](CONTRIBUTING.md#building-it-yourself). Releases are signed with the same local certificate each
  time, so macOS keeps Full Disk Access after an update.
- **An LGPL ffmpeg.** Homebrew's ffmpeg contains x264 and x265 (GPL, and patents on
  H.264/HEVC), so it can't be handed out. This builds one without them, without network
  code, with only `ffmpeg` and `ffprobe` (a minute or two):

  ```bash
  mac/Support/build-ffmpeg.sh
  ```

  `build.sh` then takes it by itself. H.264 and HEVC come from macOS's own encoders
  (VideoToolbox), for which Apple holds the licenses.
- **The update key.** Updates are signed with an EdDSA key: the app only installs what's
  signed with it. The public half is in `mac/Support/Info.plist` (`SUPublicEDKey`), the
  private half in the maintainer's keychain under the account *quickconvert*. Without it, no
  more updates can reach existing users, so keep a backup in a password manager:

  ```bash
  mac/build/Sparkle/bin/generate_keys --account quickconvert -x ~/Desktop/update-key.txt
  ```

  (and delete that file afterwards). On a new Mac, import it with `-f` instead of `-x`.

## Each release

1. **Raise the version** in `mac/Support/Info.plist` (`CFBundleShortVersionString`). The
   build number is the number of commits, so it goes up by itself.
2. **Build:**

   ```bash
   QC_UPDATE_FEED="https://raw.githubusercontent.com/JasperEppink/quickconvert/main/appcast.xml" \
   QC_DOWNLOAD_URL_PREFIX="https://github.com/JasperEppink/quickconvert/releases/latest/download/" \
   mac/build.sh --release
   ```

   This makes `mac/build/QuickConvert.dmg` (and `QuickConvert-<version>.dmg` to keep) and
   `mac/build/releases/appcast.xml`. `--release` refuses an ffmpeg with GPL parts, and
   refuses when your home folder (your user name) is still anywhere in the app.
3. **Try it** on another Mac, or as another user on this one: open the DMG, drag the app to
   Applications, allow it once (System Settings → Privacy & Security → Open Anyway), go
   through the welcome screen, convert a photo, shrink a video, try the Finder menu and the
   screen edge.
4. **Publish the release**, with only the DMG:

   ```bash
   VERSION=0.1.0
   gh release create "v$VERSION" --latest --title "QuickConvert $VERSION" --notes-file notes.md \
     mac/build/QuickConvert.dmg
   ```

   Keep the notes short and friendly: what's new, and the install steps from the README.
5. **Then publish the update**, by committing the new feed:

   ```bash
   cp mac/build/releases/appcast.xml appcast.xml
   git commit -m "Update feed: $VERSION" appcast.xml && git push
   ```

   In this order: the feed points at `…/latest/download/QuickConvert.dmg`, so the release
   must be there first. Then check that the previous version finds the update
   (gear → *Check for updates…*).

**When ffmpeg, lame or mpg123 changes version**, the source release has to match what's in the
app. `Licenses.txt` in the built app shows the versions, and which parts are LGPL:

```bash
grep -E "^ffmpeg version|^lib.*LGPL" mac/build/QuickConvert.app/Contents/Resources/Licenses.txt
```

Get each source from its official site (`brew info --json=v2 lame mpg123` gives the address
and the checksum), and make the source release before the app release that ships it:

```bash
gh release create ffmpeg-9.1 --latest=false --title "Source code of ffmpeg and its libraries" \
  --notes "QuickConvert contains ffmpeg 9.1 with lame 4.1 and mpg123 1.34.1. Their license (LGPL) asks us to offer their source code." \
  mac/build/ffmpeg-9.1.tar.xz lame-4.1.tar.gz mpg123-1.34.1.tar.bz2
```

## With a paid Apple developer account

With a *Developer ID Application* certificate (Apple Developer Program, 99 dollars a year)
the app opens on other Macs without the Open Anyway step. Store the notarisation
credentials once:

```bash
xcrun notarytool store-credentials quickconvert --apple-id <Apple ID> --team-id <Team ID>
```

and add to the build:

```bash
QC_DEVELOPER_ID="Developer ID Application: <Name> (<Team ID>)" QC_NOTARY_PROFILE=quickconvert
```

The first release signed this way is a change of signature: macOS then asks for Full Disk
Access once more.
