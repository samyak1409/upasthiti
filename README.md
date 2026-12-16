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

- **Multiple classes.** Add, rename, archive and restore classes.
- **Students.** Add them one by one or paste a whole list (`1 Aarav Sharma` per line; roll numbers are optional).
  Removing a student hides them from daily marking but **keeps their past attendance**. You can restore them later, or delete them permanently from the "Removed students" section.
- **Day-wise attendance.** Opens on today; use the arrows or the calendar to fill in past days (future days are blocked).
  Students start *unmarked*. Tapping a student toggles them between **P** and **A**; a long press clears the mark.
- **All present / All absent** buttons, with Undo. Mark the majority in one tap, then fix the few exceptions.
- **Saved instantly.** Every tap is written to the on-device database right away, so there is no Save button and nothing to lose.
- **Excel export.** Pick a From–To range (or This month, Last month, or Session from 1 April) and the classes to include.
  You get a register-style `.xlsx` with one sheet per class: students as rows, dates as columns (P/A), then Present / Absent / Days / %, and a per-day "Present" count.
  Only days on which attendance was taken become columns.
- **Automatic backup.** Pick a folder once (ideally one that syncs to Google Drive). After every change, the app writes
  `upasthiti-backup-YYYY-MM-DD.json` there and keeps the last 30 days. Restoring from such a file moves everything to a new phone.
  A private copy is also kept inside the app, and Android's own app backup includes the database.
- Dark UI, no internet permission, no accounts, no ads, no analytics.

## Tech

Flutter (Android now; the code is cross-platform except for the small backup-folder bridge in `MainActivity.kt`).

```
lib/
  data/        models, SQLite repository (sqflite), dates, pasted-list parser
  services/    Excel export (excel), backup/restore + auto-backup scheduler
  ui/          screens: home, attendance, students, export, backup, archived classes
android/.../MainActivity.kt   Storage Access Framework: pick folder, write/list/delete files, pick file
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
