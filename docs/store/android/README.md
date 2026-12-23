# Google Play: store entry and closed test (Android, v1.1.0)

Everything needed for the Play Console entry of Jouleon. The texts are ready to paste; the steps
that only the account owner (Lukas) can do are marked **(Lukas)**. Build and signing:
[docs/releasing.md, section 6](https://github.com/jouleon/jouleon/blob/main/docs/releasing.md#6-android-google-play).

| File | Content |
|------|---------|
| [listing-de.md](listing-de.md) | Store listing German (default language) |
| [listing-en.md](listing-en.md) | Store listing English (en-US) |
| [data-safety.md](data-safety.md) | Answers for "App content" → Data safety, content rating, target audience, ads, foreground service |

## App facts

| Field | Value |
|-------|-------|
| Package name (permanent) | `dev.jouleon.jouleon` |
| App name | Jouleon |
| Category | Tools (alternative: Education) |
| Price | Free, no in-app purchases, no ads |
| Minimum Android | 9 (API 28); target API 36 |
| ABIs | arm64-v8a, armeabi-v7a, x86_64 |
| Privacy policy | Public URL needed: the repository is private, so publish [docs/privacy.md](../../privacy.md) as a **public GitHub Gist** (or any public page) and enter its URL |
| Contact e-mail | required by Play, shown publicly **(Lukas)** |

## Graphics (Lukas, or an agent on request)

- App icon 512 × 512 PNG: export of `assets/logo-mark.svg` on the dark background as in
  the launcher icon (`app/android/app/src/main/res/mipmap-*`).
- Feature graphic 1024 × 500 PNG: logo plus the claim "Verlustleistung, Temperatur, Feld".
- At least 2 phone screenshots (portrait, e.g. 1080 × 2400): conversation with a result card,
  project input, loss balance. Take them on a phone from the closed-test build.

## Closed test (required before production for new personal developer accounts)

1. **(Lukas)** Create the developer account (25 USD once, identity check):
   https://play.google.com/console/signup.
2. **(Lukas)** Create the app in the Play Console (name "Jouleon", app, free) and fill in
   *App content* with [data-safety.md](data-safety.md) and the store listing texts.
3. **(Lukas)** Create the upload key and the four GitHub secrets ([docs/releasing.md of the umbrella repo](https://github.com/jouleon/jouleon/blob/main/docs/releasing.md#6-android-google-play), section 6),
   then run *Actions → Release → Run workflow* on `main`. Download the artifact
   `jouleon-1.1.0-android` and upload `jouleon-1.1.0-android.aab` to *Testing → Closed testing*
   (new track, e.g. "Beta"). On the first upload accept **Play App Signing** (Google keeps the
   app signing key; the upload key can be reset if lost).
4. **(Lukas)** Add at least **12 testers** (e-mail list or Google group) and send them the opt-in
   link. They must stay opted in for **14 days** in a row.
5. After 14 days: *Apply for production access* in the Play Console dashboard, answer the
   questions about the test, then publish to production (review usually takes a few days).

Later releases: same workflow run on the release tag, upload the AAB from the release (the
versionCode rises with the version, `scripts/package/android-version-code.sh`).
