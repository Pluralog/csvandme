# Releasing CSVandMe

Two channels from one codebase:

| | CSVandMe | CSVandMe+ |
|---|---|---|
| Channel | Mac App Store | GitHub Releases (DMG) |
| Signing | Apple Distribution + Mac App Store provisioning profile | Developer ID Application, hardened runtime |
| Packaging | installer `.pkg` (`productbuild`) | DMG, notarized and stapled |
| Command | `make appstore` | `make release-plus` |
| Upload | Transporter app | `gh release create` or the GitHub web UI |

Both builds are universal (arm64 + x86_64) and contain `PrivacyInfo.xcprivacy`. The version is
`CFBundleShortVersionString` in `Resources/Info.plist`; the build number (`CFBundleVersion`) is the
commit count (`git rev-list --count HEAD`), so every upload of a new commit gets a higher one —
commit before building a release. Override with `BUILD_NUMBER=…` if an upload must be repeated
from the same commit.

## One-time setup

Team ID `84CZYQ5UZ6` (Makefile `TEAM_ID`).

1. **Certificates** (developer.apple.com → Certificates, Identifiers & Profiles → Certificates → +),
   each from a CSR made in Keychain Access (Certificate Assistant → Request a Certificate From a
   Certificate Authority → saved to disk), then double-click the downloaded `.cer`:
   - *Apple Distribution* — signs the App Store app,
   - *Mac Installer Distribution* — signs the `.pkg` (its name in the keychain is
     “3rd Party Mac Developer Installer: …”),
   - *Developer ID Application* (G2 Sub-CA) — signs CSVandMe+; only the account holder can create it.

   `make signing-check` lists what the keychain has. Back up the private keys: Keychain Access →
   select the certificates → Export → `.p12` with a password, stored outside the repo.
2. **App ID** (Identifiers → + → App IDs → App): explicit bundle ID `de.pluralog.csvandme`, no
   capabilities needed. (CSVandMe+ needs no App ID — Developer ID apps don't use profiles.)
3. **Provisioning profile** (Profiles → + → Distribution → *Mac App Store Connect*), App ID
   `de.pluralog.csvandme`, certificate Apple Distribution → download and save as
   `signing/CSVandMe_AppStore.provisionprofile` (git-ignored). A profile expires with its
   certificate; renew both together.
4. **App Store Connect** (appstoreconnect.apple.com → Apps → + → New App): platform macOS, name
   “CSVandMe”, primary language English (U.S.), bundle ID `de.pluralog.csvandme`, SKU e.g.
   `csvandme-mac`. Agreements, Tax and Banking must be complete before a paid app can be sold.
   Texts, keywords and review notes: `docs/APPSTORE.md`.
5. **Notarization credentials** (for CSVandMe+): create an app-specific password at
   account.apple.com → Sign-In and Security → App-Specific Passwords, then
   `xcrun notarytool store-credentials CSVandMe-notary --apple-id <account email> --team-id 84CZYQ5UZ6`
   (stores it in the login keychain under the profile name the Makefile uses).
6. **Transporter** from the Mac App Store (uploads the `.pkg`, sign in with the developer Apple ID).
7. **GitHub**: create the repository, push `main`; optionally `brew install gh` and `gh auth login`.

## Every release

1. Update the version in `Resources/Info.plist` (`CFBundleShortVersionString`) and the
   “What's New” texts in `docs/APPSTORE.md`; commit.
2. `make check && make test`.
3. **App Store**
   - `make appstore` → `build/CSVandMe-<version>-<build>.pkg`.
   - Optional local test of the signed app: it only launches from `/Applications` after
     installing the pkg (`sudo installer -pkg build/CSVandMe-….pkg -target /`); an App Store
     signed app refuses to run elsewhere — test with `make app SANDBOX=1` instead.
   - Transporter → add the `.pkg` → Deliver (or `altool`, see “App Store Connect API” below). After processing (5–30 min) the build appears in
     App Store Connect → TestFlight and can be chosen on the version page.
   - Version page: screenshots, texts, build, “Add for Review” → “Submit for Review”.
4. **GitHub (CSVandMe+)**
   - `make release-plus` → `build/CSVandMePlus-<version>.dmg` (notarization takes 1–15 min;
     the target waits and staples the ticket).
   - `git tag v<version> && git push origin main v<version>`
   - `gh release create v<version> build/CSVandMePlus-<version>.dmg --title "CSVandMe <version>" --notes "…"`
     (or GitHub → Releases → Draft a new release, attach the DMG).

## App Store Connect API (`scripts/asc.py`)

With the team API key shared by all apps (App Store Connect → Users and Access → Integrations, role App Manager),
stored outside the repository as `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8` with its IDs in
`~/.appstoreconnect/asc.json` (`{"key_id": …, "issuer_id": …}`; `ASC_KEY_DIR`/`ASC_KEY_ID`/`ASC_ISSUER_ID` override), `scripts/asc.py` sets up the store listing without the web UI:
`check`, `metadata` (texts from `docs/APPSTORE.md` in all four languages, categories, URLs),
`age-rating '<json>'`, `screenshots` (the cards from `build/appstore/cards-<lang>`), `attach [build]`
(selects a processed build for the version). It never submits for review — that stays a click on
the version page. Upload without Transporter:

```sh
API_PRIVATE_KEYS_DIR=signing xcrun altool --upload-package build/CSVandMe-<version>-<build>.pkg \
  --type macos --apple-id <app id> --bundle-id de.pluralog.csvandme --bundle-version <build> \
  --bundle-short-version-string <version> --apiKey <KEY_ID> --apiIssuer <issuer id>
```

## Troubleshooting

- `codesign … ambiguous`: two identities of one kind in the keychain (e.g. an expired one) —
  delete the old one or pass the full name, e.g. `make appstore APPSTORE_APP_IDENTITY="Apple Distribution: … (84CZYQ5UZ6)"`.
- Notarization “Invalid”: `xcrun notarytool log <submission-id> --keychain-profile CSVandMe-notary`.
- ITMS-91109 “invalid extended attribute com.apple.quarantine”: a file in the bundle came from a
  download (icon, profile). The Makefile runs `xattr -cr` on the bundle and the copied profile;
  check with `pkgutil --expand-full <pkg> x && xattr -lr x | grep quarantine`.
- Upload rejected for a duplicate build number: commit or pass `BUILD_NUMBER=<higher>`.
- Gatekeeper check of the downloaded DMG: `spctl -a -t open --context context:primary-signature -v <dmg>`
  and, after copying the app, `spctl -a -vv /Applications/CSVandMePlus.app` (“source=Notarized Developer ID”).
