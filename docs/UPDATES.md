# Website updates

Website builds use Sparkle 2.11.0 through the `iActivityDirect` target. The
`iActivity` target receives updates through the Mac App Store.

The app checks on launch and hourly while automatic updates are enabled.
Signed updates download in the background. Once ready, the app waits until
its dashboard and other windows are closed, then installs and relaunches.
macOS may require administrator authorization for protected installations.

## Website integration

- Product page: https://www.mishorastudio.com/apps/iactivity
- Update feed: https://www.mishorastudio.com/appcast/iactivity
- The existing Mishora Studio product admin generates the appcast from the same
  release records used on the public app page. No separately uploaded XML feed
  is required. The HTTPS feed is dynamic. Sparkle verifies the EdDSA archive
  signature before extraction and validates the signed application.
- In the website's iActivity product settings, enter the `UPDATE_PUBLIC_KEY`
  value from `packaging/Updates.xcconfig` in **update public key (SUPublicEDKey)**.
  The corresponding private key stays in this Mac's Keychain under Sparkle
  account `iActivity`. Keep a secure backup of that key for future builds.

The dashboard uses the website's notes for the exact installed version. Sparkle
already downloads those notes during update checks. The app caches the matching
plain text for offline use, including the next release before installation.
`Resources/ReleaseNotes.md` provides a bundled fallback. Dismissal is remembered
per version and build, so a new release shows its own notes.

## Publish a release

1. Increase **Marketing Version** in the Xcode project's Build Settings for
   Debug and Release. Website builds inherit this number as `CFBundleVersion`,
   matching the website's release version. Increment the App Store build number
   separately when preparing an App Store upload.
2. Edit `Resources/ReleaseNotes.md` with this release's changes for offline use.
3. Run `./script/build_and_package.sh`. It requires a Developer ID Application
   certificate and the `iActivity-notary` profile (or `NOTARY_PROFILE`). It signs
   the app and Sparkle helpers, notarizes and staples the DMG, then generates and
   verifies its update signature.
4. In Mishora Studio's iActivity product admin, select both generated files from
   `build/updates/` (`iActivity-<version>.dmg` and
   `iActivity-<version>.dmg.signature`) in the file upload picker.
5. Add the release notes in the New version section and select **Add as update**
   for the uploaded file. Use the same notes as the bundled fallback. The
   website updates both the public version list and the appcast.
6. Check that the product admin confirms the version is live and signed in the
   feed. Verify the update from a previous updater-enabled build and check its
   dashboard after relaunch.

Existing installs without Sparkle need to install the first updater-enabled
build manually once. Production update installation requires two genuine
signed and notarized releases. For local development use `./script/build_and_run.sh`.

Reference: [Sparkle setup and publishing](https://sparkle-project.org/documentation/).
