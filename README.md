# Slide Notes

A tactile, offline-first Flutter sticky-notes app featuring a Tinder-style **Slide Notes** triage deck, dark & light themes, an AES-256 encrypted **Vault** with 9-dot directional pattern locks, and GitHub Releases **self-OTA updates**.

## Key Features
- **Notes Home (`All Notes`, `IMP Notes`, `Collections`, `Vault`)**: 2-column peeled-corner sticky note grid with distinct `LIST` cards vs plain text cards, tappable checklists, and long-press drag-and-drop reordering.
- **Tinder-Style Slide Notes Deck**: Swipe right to promote cards to **IMP Notes**, swipe left for **Unimportant**, with one-tap Undo and category scoping.
- **Sticky ↔ Full-Page Editor**: Expand any sticky card to a full-page editor with auto-continuing bullets, numbered lists, and checklists.
- **Encrypted Vault**: AES-256-GCM encrypted notes & saved device passwords (`Pattern` 3×3 with start/arrows/end markers, `Number`, `Text`), salted PBKDF2 PIN with 5-attempt lockout, Android Keystore key wrapping, `FLAG_SECURE`, and auto-lock on background.
- **Passphrase-Encrypted Backup & Restore**: Export/restore `SLIDENOTES_ENC_V1:` encrypted backups locally without uploading secrets.
- **Self-OTA Updates via GitHub Releases**: CI builds obfuscated (`--obfuscate` + R8) APKs on `main` / `v*` tags and publishes `SlideNotes.apk` to GitHub Releases; check from **Insights → Check for App Updates (OTA)**.

## Local Setup & Security
1. Copy `android/app/google-services.json.example` to `android/app/google-services.json` and fill in your Firebase config (never commit `google-services.json` or `.jks` keystores — both are gitignored).
2. Run static analysis and tests:
   ```bash
   flutter analyze
   flutter test
   ```
3. Build a hardened release APK:
   ```bash
   flutter build apk --release --obfuscate --split-debug-info=build/debug-info
   ```

## GitHub Actions Secrets (Optional for CI Releases)
Set these under **Settings → Secrets and variables → Actions** if you want signed Play/OTA releases from CI:
- `SLIDENOTES_KEYSTORE_BASE64` — Base64-encoded `.jks` release keystore
- `SLIDENOTES_KEYSTORE_PASS` — Keystore password
- `SLIDENOTES_KEY_ALIAS` — Key alias
- `SLIDENOTES_KEY_PASS` — Key password
- `GOOGLE_SERVICES_JSON_BASE64` — Base64-encoded `google-services.json`
