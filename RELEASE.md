# Making a release

A release is a tag `v<version>`. GitHub builds and signs it; you try it and publish it.

## Each release

1. Raise `CFBundleShortVersionString` in `mac/Support/Info.plist`, in a pull request.
2. Once that's merged, tag it:

   ```bash
   git fetch && git tag v0.2.0 origin/main && git push origin v0.2.0
   ```

3. *Actions → Release*: when the build is done, click *Review deployments → Approve*.
4. *Releases*: the draft is there. Try the DMG, write what's new, click *Publish*.

Installed apps get the update a few minutes later (*Update feed* commits `appcast.xml`).

**If it fails** before you publish: delete the draft and the tag (`git push origin :v0.2.0`),
fix it, and tag again. If only *Update feed* failed: *Actions → Update feed → Run workflow*.

## Once: set up GitHub

1. Two environments (*Settings → Environments*):
   - `release`: you as required reviewer, only the tag `v*`.
   - `feed`: no reviewer, the tag `v*` and the branch `main`.
2. The update key, the signing certificate and a deploy key, as secrets. First export
   *QuickConvert Local Signing* from *Keychain Access* (*My Certificates*, right-click,
   *Export*) to `~/Desktop/signing.p12`, with a new password. Then:

   ```bash
   mac/Support/fetch-sparkle.sh
   mac/build/Sparkle/bin/generate_keys --account quickconvert -x ~/Desktop/update-key.txt
   gh secret set SPARKLE_PRIVATE_KEY --env release < ~/Desktop/update-key.txt
   base64 -i ~/Desktop/signing.p12 | gh secret set SIGNING_CERTIFICATE_P12 --env release
   gh secret set SIGNING_CERTIFICATE_PASSWORD --env release   # asks for the password
   ssh-keygen -t ed25519 -N "" -C "QuickConvert feed" -f ~/Desktop/feed-key
   gh repo deploy-key add ~/Desktop/feed-key.pub --allow-write --title "Update feed"
   gh secret set FEED_DEPLOY_KEY --env feed < ~/Desktop/feed-key
   rm ~/Desktop/update-key.txt ~/Desktop/signing.p12 ~/Desktop/feed-key*
   ```

Keep the update key and the certificate (with its password) in your password manager. Lose
the update key and no update reaches existing users; another certificate makes macOS ask
everyone again for access to their folders.

## When lame, mpg123 or ffmpeg changes version

The LGPL asks to offer their source, so the release `ffmpeg-9.1` holds it. The Release
workflow stops when the app has a version that isn't there. Then add the source from the
official site (`brew info --json=v2 lame mpg123` gives the address):

```bash
gh release upload ffmpeg-9.1 lame-<version>.tar.gz
```

Leave the old file: older app versions contain it. A new ffmpeg (`VERSION` in
`mac/Support/build-ffmpeg.sh`) gets its own release `ffmpeg-<version>`, made before the tag.

## Without GitHub

`mac/build.sh --release` on your Mac does the same, with the keys from your keychain; see
the top of `mac/build.sh` for the settings. Publish the DMG yourself, then change
`appcast.xml` with a pull request.
