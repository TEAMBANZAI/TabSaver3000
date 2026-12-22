# TabSaver3000

Backs up Chrome's open windows and tabs at 12 AM, 6 AM, 12 PM and 6 PM, keeps two weeks of backups, and
restores any of them. You can change the times and how much to keep, and have every backup copied to a second
folder too. It sits in the menu bar or system tray.

Not made by or connected with Google.

## Download

Get it from the [latest release](../../releases/latest):

| System | File |
|---|---|
| Mac (Intel and Apple silicon, macOS 12 or later) | `TabSaver3000-mac.zip` |
| Windows 10 or 11 | `TabSaver3000-windows-amd64.zip` (`arm64` for Arm PCs) |
| Linux | `TabSaver3000-linux-amd64.tar.gz` (`arm64` for Arm) |

The apps aren't signed with paid certificates, so Mac and Windows warn the first time you open them.

- **Mac:** unzip, drag it to Applications and open it from there.
- **Windows:** unzip, put `TabSaver3000.exe` where you want to keep it, then open it.
- **Linux:** unpack `tabsaver3000` somewhere permanent and run it. Its dialogs need `zenity`. GNOME needs the
  AppIndicator extension to show tray icons (Ubuntu has it already); without a tray, use `--help`.

The first launch turns on automatic backups and opening at login. You can turn off either in the menu.

## How it works

- Each backup is a folder named by date and time, like `2026-12-21 18.00.00`. The files keep Chrome's own names.

  | System | Backups folder |
  |---|---|
  | Mac | `~/Library/Application Support/TabSaver3000/Backups` |
  | Windows | `%LOCALAPPDATA%\TabSaver3000\Backups` |
  | Linux | `~/.local/share/TabSaver3000/Backups` |

- Restoring closes Chrome, backs up the current tabs, swaps in the chosen backup and reopens Chrome.
- A backup missed while the computer was asleep or off runs when it's next on.
- Backups past the limit are deleted after each new one. When keeping by days, the newest 4 always stay.
- A second folder gets the same backups, inside `TabSaver3000 Backups`. If its drive is unplugged, copying
  catches up later.
- Only Chrome's `Default` profile is covered.
- Backups contain your browsing session, so keep them as private as the browser itself. Newer versions of
  Chrome also store an encrypted copy that only works on the same computer and account.

**Windows is different in one way:** Chrome locks its tab files while it's open, so a backup that's due waits
until Chrome closes. Back Up Now offers to restart Chrome.

On Mac, backups still run if you quit the app. On Windows and Linux, it needs to be running.

## Uninstall

Turn off Back Up Automatically and Open at Login in the menu, quit, then delete the app and its
`TabSaver3000` folder shown above.

## Develop

- **Mac app** (Swift, in `Sources`): `./build.sh` builds it and `./test.sh` tests it.
- **Windows and Linux app** (Go, in `desktop`): `./desktop/build.sh` builds both and `go test ./...` tests them.
- `go test -tags chrome -run Chrome .` backs up and restores a real Chrome on a throwaway profile.
- Pushing a tag like `v1.3` publishes a release, if every test passes.

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md): you're free to use, change and share this for anything that isn't
commercial. The Windows and Linux downloads include open source parts with their own licenses, listed in the
`THIRD-PARTY.txt` that comes with them.
