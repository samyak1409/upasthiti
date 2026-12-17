# Upasthiti (उपस्थिति)

A minimal, offline attendance register for teachers. Open the app, tap a class, mark attendance, and you're done.
Built so that one teacher's attendance records never depend on someone else's app, paywall, or bugs.

<p align="center">
  <img src="screenshots/01_home.png" width="240" />
  &nbsp;
  <img src="screenshots/02_attendance.png" width="240" />
  &nbsp;
  <img src="screenshots/03_paste_students.png" width="240" />
</p>

## Features

- **Multiple classes.** Add, rename, archive and restore classes. Two current classes can't have the same name.
- **Students.** One **Add students** button: type or paste names, one per line, in roll order. The app numbers them from the next free roll number. A name can't start with a digit, so a pasted numbered list (`1. Aditi`) is flagged for you to fix, never changed silently. Every student has a roll number, 1–999, unique among the class's current students; tap a student to edit their name or roll number.
  Removing a student (after a short confirmation) hides them from daily marking but **keeps their past attendance**. You can restore them later, or delete them permanently from the "Removed students" section.
- **Day-wise attendance.** Opens on today; use the arrows or the calendar to fill in past days (future days are blocked).
  Students start *unmarked*. Tapping a student toggles them between **P** and **A**; a long press clears the mark.
- **All present / All absent** buttons. Mark the majority in one tap, then fix the few exceptions.
  If the tap would change marks already made, a short confirmation dialog appears first; on an unmarked day it applies straight away.
- **Saved instantly.** Every tap is written to the on-device database right away, so there is no Save button and nothing to lose.
- **Backup folder first.** On first launch the app asks for a backup folder and can't be used until one is chosen. If that folder later disappears or access is lost, the app asks again.
  If the app has no data yet and the chosen folder already holds a backup (reinstall, new phone), it offers to restore the newest usable one right away.
- **Excel export.** Pick a From–To range (or This month, Last month, or Session from 1 April) and the classes to include.
  **Download Excel** saves straight into the backup folder (**Save directly to backup folder**, on by default). Untick it to get Android's "Save as" screen instead, which starts in the backup folder.
  The file name includes the class names, the dates and a short code for the selected classes (e.g. `#4`), so exports of different selections never replace each other; re-exporting the same selection replaces the older copy. **Share** sends the file straight to WhatsApp, Gmail and similar apps.
  You get a register-style `.xlsx` with one sheet per class: students as rows, dates as columns (P/A), then Present / Absent / Days / %.
  **Excel options** (all on by default, remembered): low attendance (below 75%) in red; daily totals (Present / Absent / % present per day); a clearer grid (weekdays, borders, shaded absences, % as `85.7%`, legend); and a summary sheet when exporting several classes.
  After downloading, the message has an **Open** button that opens the file in an Excel app.
  Only days on which attendance was taken become columns.
- **Automatic backup.** After every change, the app writes
  `upasthiti-backup-YYYY-MM-DD.json` there and keeps the last 30 days that had changes. Before a restore, the app's current data is saved in the folder as `upasthiti-before-restore-….json`, so picking the wrong file can be undone. **Share latest backup** sends a fresh copy to Google Drive, email or WhatsApp, which protects against losing the phone. Restoring from such a file moves everything to a new phone.
  A private copy is also kept inside the app, and Android's own app backup includes the database.
- Dark UI with text 25% larger than Android's default (the phone's own font-size setting still applies on top), no internet permission, no accounts, no ads, no analytics.

## Maker's mark and sample data

Every full screen ends with `CRAFTED WITH ♥ BY SAMYAK`, the same mark and behaviour as in Samyak's alarm apps. A single tap on SAMYAK opens samyak1409.github.io after a 1 s wait. **Seven quick taps** on the mark (each within 1 s of the last) load **sample data for testing**, but **only if the app has no data, a backup folder is chosen, and that folder holds no backup files** (pick a new, empty folder for testing); then a toast confirms it. Otherwise the taps do nothing, so real data and backups are never touched.

The sample data has four Maths classes (11-A, 11-B, 12-A, 12-B) with 30–40 students each, attendance for the last 30 days (never today), Tuesdays and 2–3 random other days as holidays, a few students below 75%, one student who left mid-month, and one archived class.

## Tech

Flutter. **Android only for now:** the backup-folder bridge (`MainActivity.kt`) exists only on Android, and the app can't be used without a backup folder. Everything else is cross-platform, so an iOS version would need just that bridge.

```
lib/
  data/        models, SQLite repository (sqflite), dates, pasted-list parser
  services/    Excel export (excel), backup/restore + auto-backup scheduler
  ui/          screens: setup, home, attendance, students, export, backup, archived classes
android/.../MainActivity.kt   Storage Access Framework: pick folder, write/list/delete files, pick file, "Save as"
test/        repository, parser, export, backup and widget-flow tests
```

Design rules:
- Dates are stored as local `yyyy-MM-dd` strings, so a time-zone change can never move a record to another day.
- Foreign keys use `ON DELETE CASCADE`. Restore runs in a single transaction: if the backup file is invalid, nothing changes.
- The marking screen chains its writes so they reach the database in tap order.

## Build & install

```bash
flutter test
flutter build apk --release
# then install build/app/outputs/flutter-apk/app-release.apk on the phone
```

### Release signing key (important)

Release builds are signed with `android/app/upasthiti-release.jks`, whose passwords are in `android/key.properties`.
Both files are **git-ignored**. **Keep a copy of both somewhere safe** (for example, a password manager).
Android only installs an update over the existing app if it is signed with the same key. Without the key you would have to
uninstall the app (which deletes its data) and restore from a backup.
If `key.properties` is missing, the build falls back to the debug key.
