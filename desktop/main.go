// TabSaver3000 for Windows and Linux: a tray app that backs up and restores Chrome's tabs.
package main

import (
	"fmt"
	"os"

	"fyne.io/systray"
)

var version = "dev" // set when a release is built

const usage = `TabSaver3000 %s

With no options it runs in the system tray. For desktops without one:
  --backup          back up now, then exit
  --list            list the backups, newest first
  --restore NAME    restore a backup; closes and reopens Chrome
  --version         show the version
`

func main() {
	if len(os.Args) > 1 {
		if err := command(os.Args[1:]); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if !onlyInstance() {
		return // already in the tray
	}
	systray.Run(newApp().ready, nil)
}

func command(args []string) error {
	settings := loadSettings()
	store := settings.store()
	switch {
	case args[0] == "--backup":
		b, err := store.backUp(true)
		if err != nil {
			return err
		}
		fmt.Println(b.Name())
		if settings.SecondFolder != "" {
			return store.copyAll(settings.SecondFolder)
		}
	case args[0] == "--list":
		for _, b := range store.listWith(settings.SecondFolder) {
			fmt.Printf("%s  %d files  %.1f MB\n", b.Name(), b.Files, float64(b.Bytes)/1e6)
		}
	case args[0] == "--restore" && len(args) == 2:
		for _, b := range store.listWith(settings.SecondFolder) {
			if b.Name() == args[1] {
				return restoreInChrome(store, b)
			}
		}
		return fmt.Errorf("There's no backup named %q. Use --list to see them.", args[1])
	case args[0] == "--version":
		fmt.Println(version)
	default:
		fmt.Printf(usage, version)
	}
	return nil
}
