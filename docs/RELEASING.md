# Releasing

Psyflow updates itself with [Sparkle](https://sparkle-project.org). Everything is hosted on GitHub
releases: each release carries `Psyflow-X.Y.Z.zip` and an `appcast.xml`, and the app reads
`https://github.com/sai-vmax/Psyflow/releases/latest/download/appcast.xml` once a day
(`SUFeedURL` in `Resources/Info.plist`). Users get an update window with the release notes and
Install Update / Skip This Version / Remind Me Later, plus "Check for Updates…" in the menu.

`.github/workflows/release.yml` does the build, signing and upload when a `v*` tag is pushed.

## One-time setup

1. Generate the EdDSA key pair. `generate_keys` is in the Sparkle download
   (`Sparkle-2.x.tar.xz` on Sparkle's GitHub releases page), or in this repo after a `swift build`
   at `.build/artifacts/sparkle/Sparkle/bin/generate_keys`:

   ```sh
   ./bin/generate_keys
   ```

   It stores the private key in your login Keychain and prints the public key.

2. Put the public key in `Resources/Info.plist` as `SUPublicEDKey`, replacing
   `REPLACE_WITH_PUBLIC_ED_KEY`. Until then the updater stays off, so local builds never check.

3. Add the private key as a repository secret named `SPARKLE_PRIVATE_KEY`:

   ```sh
   ./bin/generate_keys -x sparkle_private_key.txt
   gh secret set SPARKLE_PRIVATE_KEY --repo sai-vmax/Psyflow < sparkle_private_key.txt
   rm sparkle_private_key.txt
   ```

Keep the Keychain item backed up. If the private key is lost, installed copies can't verify new
updates and users have to download a new build by hand.

### Signing certificate (optional, free, recommended)

Without it, releases are ad hoc signed and macOS treats every update as a new app for
Accessibility and Microphone. A self-signed certificate keeps the grants across updates.

1. Create the certificate, either way:

   - Keychain Access › Certificate Assistant › Create a Certificate. Name `Psyflow Release`,
     Identity Type Self-Signed Root, Certificate Type Code Signing. Tick "Let me override
     defaults" and set the validity to 3650 days (the default is one year). Then in My
     Certificates, right-click it › Export, save as `cert.p12` and set a password.
   - Or with the system openssl:

     ```sh
     /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Psyflow Release" \
       -addext "basicConstraints=critical,CA:false" \
       -addext "keyUsage=critical,digitalSignature" \
       -addext "extendedKeyUsage=critical,codeSigning" \
       -keyout key.pem -out cert.pem
     /usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -name "Psyflow Release" \
       -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 -out cert.p12
     rm key.pem cert.pem
     ```

     It asks for the export password.

2. Add it as repository secrets, then delete the exported file:

   ```sh
   base64 -i cert.p12 | gh secret set SIGNING_CERT_P12 --repo sai-vmax/Psyflow
   gh secret set SIGNING_CERT_PASSWORD --repo sai-vmax/Psyflow
   rm cert.p12
   ```

The workflow imports it into a temporary keychain, signs with it, and deletes the keychain at
the end. Without both secrets it builds ad hoc and says so in the job log.

Back up the certificate (Keychain Access, or keep `cert.p12` somewhere safe instead of deleting
it). If it ever changes, whether replaced, lost or expired, every user has to re-grant
Accessibility once after the next update.

## Each release

1. In `Resources/Info.plist`, bump `CFBundleShortVersionString` (e.g. `0.2.0`) and
   `CFBundleVersion`. `CFBundleVersion` is a plain integer that goes up by one every release;
   Sparkle compares it, not the X.Y.Z string, to decide whether an update is newer. Never reuse
   one.
2. Add a `## [0.2.0]` section to `CHANGELOG.md`. It becomes the GitHub release notes and the text
   in the update window (markdown).
3. Commit, then tag and push:

   ```sh
   git tag v0.2.0 && git push origin main v0.2.0
   ```

The workflow checks that the tag matches `CFBundleShortVersionString`, runs the tests, builds
the app, signs the zip and publishes the release. If no CHANGELOG section matches, it falls back
to the body of a release you already created for that tag. Drafts and pre-releases are not
"latest", so they don't reach users.

## Unsigned builds

Psyflow has no Apple Developer ID (a paid account), so releases are self-signed (or ad hoc
without the certificate secrets) and not notarized:

- First install: Gatekeeper blocks the app once. On macOS 14, right-click the app and choose
  Open. On macOS 15 and later, try to open it, then go to System Settings → Privacy & Security
  and click Open Anyway.
- Updates through Sparkle install without that prompt. They are verified with the EdDSA
  signature instead of Apple's.
- With an ad hoc signature (no certificate secrets), macOS may treat an updated copy as a new app
  for Accessibility and Microphone. If dictation stops inserting text after an update, turn
  Psyflow off and on again in System Settings → Privacy & Security → Accessibility.
