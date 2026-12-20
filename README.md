# Upasthiti (उपस्थिति)

An offline attendance register for teachers. Open the app, tap a class, mark attendance — a class of 40 takes under a minute, and every mark is saved the moment it's made.

<p align="center">
  <img src="screenshots/01_home.png" width="240" />
  &nbsp;
  <img src="screenshots/02_attendance.png" width="240" />
  &nbsp;
  <img src="screenshots/03_paste_students.png" width="240" />
</p>

Walkthroughs: [DEMO.md](DEMO.md) (10 min) · [DEMO-QUICK.md](DEMO-QUICK.md) (3–5 min).

## Features

- **Attendance in a few taps.** Opens on today. Tap a student for P or A, hold to clear; **All present** handles the majority, then fix the few absentees. Past days are one arrow away. **Clear** wipes the day. Bulk buttons never overwrite or clear marks without asking.
- **Students from a pasted list.** Paste names straight from WhatsApp or Excel, one per line; roll numbers are assigned in order. A numbered list (`1. Aditi`) is flagged, never silently altered. Students who leave keep their history and can be brought back, even if their roll number has since been reused.
- **Excel, ready to hand in.** Any date range (This month, Last month, Session, from 1 July by default), any classes. One register-style sheet per class with P/A per day, totals and percentages; below-75% students in red, daily totals and a summary sheet across classes. Saved to the backup folder and opened in one tap, or shared to WhatsApp or Gmail. Re-exporting the same selection updates the same file instead of piling up copies. The 75% limit and the session start month can be changed.
- **A backup that can't be forgotten.** The app won't start without a backup folder. All data lives in one readable file, `upasthiti-backup.json`, kept current whenever you leave the app and checked against the app at every start. Writes are atomic, so a crash mid-save can't corrupt it.
  - **Reinstall or a new phone:** choose the same folder and the app offers to restore it, showing what the backup holds first.
  - **Restoring a file:** the app compares the file with the current data side by side and warns if it's older or has less.
  - **Losing the phone:** "Share latest backup" sends a copy to Drive or email.
- **Private by design.** No internet permission, no accounts, no ads, no analytics. Dark UI with text slightly larger than Android's default.

**Sample data:** tap `CRAFTED WITH ♥ BY SAMYAK` seven times in an empty app (with a backup folder holding no backup) to load four Maths classes with a month of realistic attendance. The guard conditions mean it can never touch real data.

## Tech

Flutter, Android-only for now: the one platform-specific piece is the Storage Access Framework bridge in `MainActivity.kt`; everything else is cross-platform.

```
lib/data/      models, SQLite repository, dates, name and roll rules, sample data
lib/services/  Excel export, backup/restore
lib/ui/        screens and dialogs
android/.../MainActivity.kt   folder and file access, Save as, open file
test/          repository, rules, export, backup and widget tests
```

Dates are stored as local `yyyy-MM-dd`, so a time-zone change can never move a record to another day. Restores run in a single transaction: an invalid file changes nothing.

## Build

```bash
flutter test
# 64-bit ARM (all modern phones): ~18 MB
flutter build apk --release --target-platform android-arm64 --split-debug-info=build/symbols
# install build/app/outputs/flutter-apk/app-release.apk
```

**Signing key:** release builds use `android/app/upasthiti-release.jks` with passwords in `android/key.properties`. Both are git-ignored — **keep a safe copy of both**, since updates only install over the app when signed with the same key. Without `key.properties` the build falls back to the debug key.

## Releasing an update

The app checks GitHub's latest release on opening, and from ⋮ → Check for updates. "Later" works until 24 hours after the first skip; then updating is required.

Versions are whole numbers, one per release (v1 and v2 are tags on old commits; v3 is the first with the updater).

1. Set `version:` in `pubspec.yaml` to `N.0.0+N` (e.g. `4.0.0+4`) and commit.
2. `git tag -a v4 -m "What's new (shown in the app)"`
3. `git push && git push --tags`

`.github/workflows/release.yml` then tests, builds, signs and publishes the APK. One-time setup: repo secrets `KEYSTORE_BASE64` (`base64 -i android/app/upasthiti-release.jks`), `STORE_PASSWORD`, `KEY_PASSWORD`, `KEY_ALIAS` (from `android/key.properties`).
