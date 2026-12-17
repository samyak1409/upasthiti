# Upasthiti demo (about 10 minutes)

A walkthrough to show the app to someone, or to check everything yourself. Each step: **what to do** → what you'll see.
Short version: [DEMO-QUICK.md](DEMO-QUICK.md).

**Before you start:** Android Settings → Apps → Upasthiti → Storage → **Clear storage**. (Only do this on a test phone, or after a backup.)

## 1. First launch (1 min)
1. **Open the app** → "Welcome to Upasthiti". It asks for a backup folder first, and can't be used without one.
2. **Choose backup folder** → in Android's picker, create a new folder, e.g. `Upasthiti Demo` → **Use this folder** → **Allow**.
   → Home: "No classes yet".
3. **Tap "CRAFTED WITH ♥ BY SAMYAK" at the bottom 7 times** → "Sample data added: 4 classes + 1 archived".
   → Four Maths classes with 30–40 students each and the last 30 days of attendance (Tuesdays are holidays).

## 2. Add your own class (2 min)
1. **+ Add class** → type `11-C Maths` → **Add** → the Students screen opens by itself.
   → Point out: class names are unique and at most 20 characters.
2. **Add students** → paste or type, one per line:
   `Aditi Sharma` / `Diya Patel` / `Kriti Jain`
   → "Will get roll no. 1 to 3, in this order." → **Add 3** → "Added 3 students".
   → Point out: type `1. Aditi` on a line and it's flagged ("starts with a number"); roll numbers are given by the app.
3. **Tap Diya** → change her roll to `5` → **Save**. Try roll `1` → "Roll 1 is taken by Aditi Sharma."

## 3. Take attendance (2 min)
1. **Back to Home** → 11-C Maths shows "Not taken today · 3 students".
2. **Tap 11-C Maths** → today's date, all students unmarked, with the hint "Tap a student: present / absent · Hold: clear".
3. **Tap Aditi** → P · **tap again** → A · **hold** → mark cleared.
4. **All present** → everyone P. **Tap Kriti** → A. Counts update: 2 Present · 1 Absent.
5. **All present again** → "Mark everyone present? 1 student marked absent will become present." → **Cancel**. (It never overwrites marks without asking.)
6. **◀ arrow** → yesterday (past days can be filled in; ▶ stops at today).
7. **Back to Home** → "Done · 2 present, 1 absent".

## 4. Remove and bring back (1.5 min)
1. **Home → ⋮ on 11-C Maths → Students → remove icon next to Kriti** → "Their past attendance is kept…" → **Remove**.
   → Kriti moves to "Removed students (1)".
2. **Removed students → ⋮ on Kriti → Restore** → she's back.
3. **Home → ⋮ on 11-C Maths → Archive** → "It moves to "Archived classes"…" → **Archive**.
4. **Home → ⋮ (top right) → Archived classes** → 11-C Maths and the sample's old class are there → **⋮ → Restore** on 11-C Maths.

## 5. Export to Excel (1.5 min)
1. **Home → Export icon** (top right).
2. **Session (from 1 Jul)** → period set. Under Classes, tick **11-A Maths** only.
   → Point out "Excel options" (low attendance in red, daily totals, clearer grid, summary sheet), all on.
3. **Download Excel** → "Saved to Upasthiti Demo as Attendance 11-A Maths … (#…).xlsx" → **Open**.
   → In Excel / Sheets: one row per student, P/A per day, totals, % and below-75% names in red.
4. Back in the app, tick all four classes → **Share** → the file goes to WhatsApp, Gmail, etc. (4 sheets + a summary sheet).

## 6. Backup (1 min)
1. **Home → Backup icon** → "Automatic backup is on", last backup time, the folder name.
   → Point out "How it works": one file, `upasthiti-backup.json`, updated whenever you leave the app.
2. **Back up now** → "Backed up".
3. **Share latest backup** → send a copy to Google Drive or email (protects against losing the phone).

## 7. The phone is reset: everything comes back (1 min)
1. **Leave the app** (home button), so the backup is up to date.
2. Android Settings → Apps → Upasthiti → Storage → **Clear storage** → **open the app**.
3. **Choose backup folder** → pick `Upasthiti Demo` again
   → "Backup found (6 classes, … students, last attendance …)" → **Restore it**.
   → Home is exactly as before, including 11-C Maths and today's marks.

**Done.** To finish clean: clear storage again and delete the `Upasthiti Demo` folder in the Files app.
