# Making a release

For maintainers: how a new version gets from this repository to people's Macs.

- Each release is a GitHub release with **one file, `QuickConvert.dmg`**, so people who
  aren't technical see one download. The README links straight to
  `…/releases/latest/download/QuickConvert.dmg`.
- The update feed is `appcast.xml` in this repository; the app reads it from
  `raw.githubusercontent.com`.
- The source of ffmpeg and of the LGPL libraries it brings (lame and mpg123), which their
  license asks to offer, has a release of its own (`ffmpeg-<version>`).

## Each release

GitHub does the work; trying it and publishing it stay yours.

1. **Raise the version** in `mac/Support/Info.plist` (`CFBundleShortVersionString`), and get
   that into `main`. The build number is the number of commits, so it goes up by itself.
2. **Tag that commit:**

   ```bash
   git fetch && git tag v0.2.0 origin/main && git push origin v0.2.0
   ```

   [release.yml](.github/workflows/release.yml) checks that the tag fits the version and is in
   `main`, runs the tests and builds the app.
3. **Give your OK** when GitHub asks for it (the run under *Actions* → *Review deployments*).
   Then the app is signed, and a draft release with `QuickConvert.dmg` is ready.
4. **Try the draft** on another Mac, or as another user on this one: open the DMG, drag the
   app to Applications, allow it once (System Settings → Privacy & Security → Open Anyway), go
   through the welcome screen, convert a photo, shrink a video, try the Finder menu and the
   screen edge.
5. **Write what's new** in the draft, short and friendly, and **publish** it, as the latest
   release and within 90 days (GitHub keeps the signed feed that long).
   [feed.yml](.github/workflows/feed.yml) then checks that the download link gives this DMG
   and commits the new feed to `appcast.xml` on `main`. That order matters: the feed points at
   `…/latest/download/QuickConvert.dmg`, so the release must be there first.
6. **Check** that the previous version finds the update (gear → *Check for updates…*).

When something goes wrong:

- **Before publishing**: delete the draft if there is one, and run the failed jobs again. If
  the code has to change, delete the tag too (`git push origin :v0.2.0`), and tag the new
  commit.
- **The feed wasn't updated**: installed apps don't see the new version yet, nothing else is
  wrong. *Actions* → *Update feed* → *Run workflow*, with the tag.
- **Rehearsing**: *Actions* → *Release* → *Run workflow* builds and signs with
  throwaway keys, and makes no release. Pull requests that change the build scripts do that by themselves.

## When ffmpeg, lame or mpg123 changes version

The source release has to match what's in the app. Homebrew's lame and mpg123 change version by
themselves, so the Release workflow stops when the app has one that isn't in the source release
(`mac/Support/check-sources.py`). `Licenses.txt` in the built app shows the versions, and which
parts are LGPL:

```bash
grep -E "^ffmpeg version|^lib.*LGPL" mac/build/QuickConvert.app/Contents/Resources/Licenses.txt
```

Get each source from its official site (`brew info --json=v2 lame mpg123` gives the address
and the checksum). For a new lame or mpg123, add it to the source release of this ffmpeg,
say so in its text, and leave the old file there for the app versions that contain it:

```bash
gh release upload ffmpeg-9.1 lame-<version>.tar.gz
```

A new ffmpeg (`VERSION` in `mac/Support/build-ffmpeg.sh`) gets a source release of its own,
before the app is built: the workflow takes ffmpeg's source from there.

```bash
gh release create ffmpeg-9.1 --latest=false --title "Source code of ffmpeg and its libraries" \
  --notes "QuickConvert contains ffmpeg 9.1 with lame 4.1 and mpg123 1.34.1. Their license (LGPL) asks us to offer their source code." \
  mac/build/ffmpeg-9.1.tar.xz lame-4.1.tar.gz mpg123-1.34.1.tar.bz2
```

## Once for the repository

The keys are in a GitHub environment, so only the signing job of a `v*` tag can get them, and
only after your OK. That job runs nothing but Apple's and Sparkle's tools: the app is built
before it, on a machine without keys.

1. *Settings → Environments → New environment*, named `release`:
   - *Required reviewers*: yourself, with *Prevent self-review* off.
   - *Deployment branches and tags*: *Selected branches and tags*, with one rule: the **tag** `v*`.
2. **The update key** (the existing one, see [below](#once-per-mac)):

   ```bash
   mac/Support/fetch-sparkle.sh
   mac/build/Sparkle/bin/generate_keys --account quickconvert -x ~/Desktop/update-key.txt
   gh secret set SPARKLE_PRIVATE_KEY --env release < ~/Desktop/update-key.txt
   rm ~/Desktop/update-key.txt
   ```
3. **The signing certificate** (the existing one; another one makes macOS ask everyone for
   Full Disk Access again). In *Keychain Access*, under *My Certificates*, right-click
   *QuickConvert Local Signing* → *Export*, save it on the desktop as `signing.p12`, with a new
   long password. Then (the second command asks for that password):

   ```bash
   base64 -i ~/Desktop/signing.p12 | gh secret set SIGNING_CERTIFICATE_P12 --env release
   gh secret set SIGNING_CERTIFICATE_PASSWORD --env release
   ```

   Keep `signing.p12` and its password in your password manager, next to the update key, and
   delete it from the desktop.

The workflow stops when one of these isn't the key or certificate of the versions before.

**For the feed**: `main` only takes pull requests (ruleset *Protect main*), so *Update feed*
pushes with a deploy key of its own, the one exception to that rule.

1. *Settings → Environments → New environment*, named `feed`. No reviewers (publishing the
   release is your OK); *Deployment branches and tags*: the **tag** `v*` and the **branch**
   `main` (for *Run workflow*).
2. A key that can only write to this repository:

   ```bash
   ssh-keygen -t ed25519 -N "" -C "QuickConvert feed" -f ~/Desktop/feed-key
   gh repo deploy-key add ~/Desktop/feed-key.pub --allow-write --title "Update feed"
   gh secret set FEED_DEPLOY_KEY --env feed < ~/Desktop/feed-key
   rm ~/Desktop/feed-key ~/Desktop/feed-key.pub
   ```

   No backup needed: when it's lost, make a new one the same way.
3. The ruleset *Protect main* (*Settings → Rules*) has *Deploy keys* in its bypass list.

## Once per Mac

Only for building on your own Mac, as [by hand](#by-hand) does.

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

## By hand

Without GitHub Actions, on a Mac with everything from [Once per Mac](#once-per-mac):

1. **Build**, on the commit of the release:

   ```bash
   QC_UPDATE_FEED="https://raw.githubusercontent.com/JasperEppink/quickconvert/main/appcast.xml" \
   QC_DOWNLOAD_URL_PREFIX="https://github.com/JasperEppink/quickconvert/releases/latest/download/" \
   mac/build.sh --release
   mac/Support/check-sources.py mac/build/QuickConvert.app
   ```

   This makes `mac/build/QuickConvert.dmg` (and `QuickConvert-<version>.dmg` to keep) and
   `mac/build/releases/appcast.xml`. `--release` refuses an ffmpeg with GPL parts, and
   refuses when your home folder (your user name) is still anywhere in the app.
2. **Try it**, as above, and **publish the release**, with only the DMG. `notes.md` starts from
   [.github/release-notes.md](.github/release-notes.md):

   ```bash
   VERSION=0.2.0
   gh release create "v$VERSION" --latest --title "QuickConvert $VERSION" --notes-file notes.md \
     mac/build/QuickConvert.dmg
   ```
3. **Then publish the update**, with a pull request that changes only the feed. (*Update feed*
   on GitHub fails for this release, because GitHub didn't build it. That's fine.)

   ```bash
   git switch -c "feed/$VERSION" origin/main
   cp mac/build/releases/appcast.xml appcast.xml
   git commit -m "Update feed: $VERSION" appcast.xml && git push -u origin HEAD
   gh pr create --fill
   ```

   and merge it once its checks are green.

## With a paid Apple developer account

With a *Developer ID Application* certificate (Apple Developer Program, 99 dollars a year)
the app opens on other Macs without the Open Anyway step. Store the notarisation
credentials once:

```bash
xcrun notarytool store-credentials quickconvert --apple-id <Apple ID> --team-id <Team ID>
```

and add to the build [by hand](#by-hand) (the Release workflow would need this certificate and
the credentials as secrets, and the new signature in its check):

```bash
QC_DEVELOPER_ID="Developer ID Application: <Name> (<Team ID>)" QC_NOTARY_PROFILE=quickconvert
```

The first release signed this way is a change of signature: macOS then asks for Full Disk
Access once more.
