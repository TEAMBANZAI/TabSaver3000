# TabSaver3000

Backs up Chrome's open windows and tabs (`~/Library/Application Support/Google/Chrome/Default/Sessions`)
at 00:00, 06:00, 12:00 and 18:00, keeps two weeks of backups, and restores any of them. The times and
the amount kept can be changed.
Universal (Intel and Apple silicon), macOS 12 or later.

**Install:** drag `build/TabSaver3000.app` to Applications and open it once. That turns on automatic
backups and adds a floppy disk icon to the menu bar, which comes back at each login. Closing the window
leaves the icon; there's no Dock icon. Backups still run on schedule if you quit it, because macOS starts
the app for a moment at each backup time.

**Backups** are in `~/Library/Application Support/TabSaver3000/Backups`, one folder per backup, named
like `2026-12-21 18.00.00`. The files inside keep Chrome's own names.

- A backup missed while the Mac was asleep runs on wake; one missed while it was off runs at login.
- **Schedule:** click Change… (or Schedule… in the menu) to pick up to 24 times a day, and to keep backups for a
  number of days or keep a fixed number of them.
- Backups past the limit are deleted after each new backup. When keeping by days, the newest 4 always stay.
- Restoring quits Chrome, backs up the current tabs, swaps in the chosen backup and reopens Chrome.
- **Second folder:** tick "Also copy to" and choose a folder to keep a copy of every backup there too, inside
  `TabSaver3000 Backups`, with the same limit. If its drive is unplugged, copying catches up later.
- Only Chrome's `Default` profile is covered.

**Uninstall:** untick "Back Up Automatically" and "Open at Login" in the menu, quit, then delete the app and `~/Library/Application Support/TabSaver3000`.

**Develop:** `./build.sh` builds the app; `./test.sh` tests backup, retention and restore on throwaway folders.
