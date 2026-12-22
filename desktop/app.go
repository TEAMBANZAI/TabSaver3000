package main

import (
	_ "embed"
	"errors"
	"fmt"
	"os"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"

	"fyne.io/systray"
	"github.com/ncruces/zenity"
)

const (
	tickEvery     = 5 * time.Second
	retryAfter    = 10 * time.Minute
	recentShown   = 8
	closeInterval = time.Hour // Windows: how soon after a backup closing Chrome makes another
)

// App is the tray icon and the schedule. Everything it does runs on one goroutine, in loop.
type App struct {
	settings Settings
	backups  []Backup
	do       chan func()
	dialog   sync.Mutex // held while a dialog is open

	backupProblem, copyProblem string
	waiting                    bool // a backup is due but Chrome has its files locked
	wasLocked                  bool
	notBefore                  time.Time

	last, next, problem, backUpNow, restore, automatic, schedule, keep, second, login *systray.MenuItem
	recent                                                                            [recentShown]*systray.MenuItem
	presets                                                                           map[int]*systray.MenuItem
	custom                                                                            *systray.MenuItem
}

func newApp() *App {
	return &App{settings: loadSettings(), do: make(chan func(), 16), presets: map[int]*systray.MenuItem{}}
}

func (a *App) ready() {
	systray.SetTooltip("TabSaver3000")
	a.last = systray.AddMenuItem("", "")
	a.next = systray.AddMenuItem("", "")
	a.last.Disable()
	a.next.Disable()
	a.problem = a.item(nil, "⚠ Something needs attention…", a.showProblem)
	systray.AddSeparator()
	a.backUpNow = a.item(nil, "Back Up Now", a.backUpClicked)
	a.restore = systray.AddMenuItem("Restore Tabs", "")
	for i := range a.recent {
		a.recent[i] = a.item(a.restore, "", func() {
			if i < len(a.backups) {
				a.confirmRestore(a.backups[i])
			}
		})
	}
	a.item(a.restore, "All Backups…", a.chooseBackup)
	a.item(nil, "Open Backups Folder", func() {
		if err := errors.Join(os.MkdirAll(a.store().Root, 0o700), openFolder(a.store().Root)); err != nil {
			a.tell("Couldn't open the folder", err.Error())
		}
	})
	systray.AddSeparator()
	a.automatic = a.check("Back Up Automatically", a.toggleAutomatic)
	a.schedule = systray.AddMenuItem("Backup Times", "")
	for _, hours := range []int{1, 2, 3, 4, 6, 8, 12, 24} {
		a.presets[hours] = a.item(a.schedule, presetTitle(hours), func() { a.setTimes(everyHours(hours)) })
	}
	a.custom = a.item(a.schedule, "Custom Times…", a.askTimes)
	a.keep = a.item(nil, "", a.askKeep)
	a.second = a.check("", a.toggleSecond)
	a.login = a.check("Open at Login", a.toggleLogin)
	systray.AddSeparator()
	a.item(nil, "Quit TabSaver3000", systray.Quit)

	// Starts with the computer unless that's been turned off. Also corrects the path if the app moved.
	if opensAtLogin() || !a.settings.LoginWasSetUp {
		if setOpensAtLogin(true) == nil {
			a.settings.LoginWasSetUp = true
			a.settings.save()
		}
	}
	go a.loop()
}

func (a *App) item(parent *systray.MenuItem, title string, action func()) *systray.MenuItem {
	var m *systray.MenuItem
	if parent == nil {
		m = systray.AddMenuItem(title, "")
	} else {
		m = parent.AddSubMenuItem(title, "")
	}
	a.onClick(m, action)
	return m
}

func (a *App) check(title string, action func()) *systray.MenuItem {
	m := systray.AddMenuItemCheckbox(title, "", false)
	a.onClick(m, action)
	return m
}

func (a *App) onClick(m *systray.MenuItem, action func()) {
	go func() {
		for range m.ClickedCh {
			a.do <- action
		}
	}()
}

func (a *App) loop() {
	a.wasLocked = a.store().locked()
	a.copyToSecond()
	a.tick()
	a.refresh()
	ticker := time.NewTicker(tickEvery)
	for count := 1; ; count++ {
		select {
		case action := <-a.do:
			action()
			a.refresh()
		case <-ticker.C:
			if a.tick() || count%12 == 0 {
				a.refresh()
			}
		}
	}
}

func (a *App) store() Store { return a.settings.store() }

// tick backs up if a scheduled time has come, or if Chrome has just let go of its files on
// Windows, where that's the only chance to copy them. Checking the clock this way also
// catches up after sleep. It reports whether anything changed.
func (a *App) tick() bool {
	if !a.settings.Automatic || time.Now().Before(a.notBefore) {
		return false
	}
	newest := time.Time{}
	if len(a.backups) == 0 {
		a.backups = a.store().list()
	}
	if len(a.backups) > 0 {
		newest = a.backups[0].Date
	}
	due := newest.Before(a.settings.Plan.currentSlot(time.Now()))
	locked := a.store().locked()
	justClosed := a.wasLocked && !locked && time.Since(newest) > closeInterval
	a.wasLocked = locked
	if !due && !justClosed {
		return false
	}
	if locked {
		changed := !a.waiting
		a.waiting = true
		return changed
	}
	a.backUp()
	return true
}

func (a *App) backUp() error {
	_, err := a.store().backUp(true)
	a.waiting = errors.Is(err, errLocked)
	switch {
	case err == nil:
		a.backupProblem = ""
		a.notBefore = time.Time{}
	case !a.waiting:
		a.backupProblem = err.Error()
		a.notBefore = time.Now().Add(retryAfter)
	}
	a.copyToSecond()
	a.backups = a.store().listWith(a.settings.SecondFolder)
	return err
}

func (a *App) copyToSecond() {
	a.copyProblem = ""
	if a.settings.SecondFolder != "" {
		if err := a.store().copyAll(a.settings.SecondFolder); err != nil {
			a.copyProblem = err.Error()
		}
	}
}

func (a *App) problems() string {
	var lines []string
	if a.backupProblem != "" {
		lines = append(lines, "The last backup failed. "+a.backupProblem+".")
	}
	if a.copyProblem != "" {
		lines = append(lines, "The second folder isn't up to date. "+a.copyProblem+".")
	}
	return strings.Join(lines, "\n\n")
}

func friendly(t time.Time) string {
	now := time.Now()
	day := func(t time.Time) string { return t.Format("2006-01-02") }
	switch day(t) {
	case day(now):
		return "Today at " + t.Format("3:04 PM")
	case day(now.AddDate(0, 0, -1)):
		return "Yesterday at " + t.Format("3:04 PM")
	case day(now.AddDate(0, 0, 1)):
		return "Tomorrow at " + t.Format("3:04 PM")
	}
	return t.Format("Mon, Jan 2 at 3:04 PM")
}

func (a *App) refresh() {
	plan := a.settings.Plan
	a.backups = a.store().listWith(a.settings.SecondFolder)
	last, next := "No backups yet", "Automatic backups are off"
	if len(a.backups) > 0 {
		last = "Last backup: " + friendly(a.backups[0].Date)
	}
	if a.settings.Automatic {
		next = "Next: " + friendly(plan.nextSlot(time.Now()))
		if a.waiting {
			next = "Next: when Chrome closes"
		}
	}
	a.last.SetTitle(last)
	a.next.SetTitle(next)
	systray.SetTooltip("TabSaver3000\n" + last + "\n" + next)
	if a.problems() == "" {
		a.problem.Hide()
		systray.SetIcon(iconNormal)
	} else {
		a.problem.Show()
		systray.SetIcon(iconWarning)
	}
	for i, m := range a.recent {
		if i < len(a.backups) {
			m.SetTitle(friendly(a.backups[i].Date) + "…")
			m.Show()
		} else {
			m.Hide()
		}
	}
	setEnabled(a.restore, len(a.backups) > 0)
	setChecked(a.automatic, a.settings.Automatic)
	matched := false
	for hours, m := range a.presets {
		same := slices.Equal(everyHours(hours), plan.Times)
		matched = matched || same
		m.SetTitle(presetTitle(hours) + mark(same))
	}
	if matched {
		a.custom.SetTitle("Custom Times…")
	} else {
		a.custom.SetTitle("Custom: " + plan.timesText() + "…" + mark(true))
	}
	a.keep.SetTitle("Keep: " + plan.keepText() + "…")
	if a.settings.SecondFolder == "" {
		a.second.SetTitle("Also Copy to a Second Folder…")
	} else {
		a.second.SetTitle("Also Copy to " + a.settings.SecondFolder)
	}
	setChecked(a.second, a.settings.SecondFolder != "")
	setChecked(a.login, opensAtLogin())
}

func presetTitle(hours int) string {
	switch hours {
	case 1:
		return "Every Hour"
	case 24:
		return "Once a Day, at Midnight"
	}
	return fmt.Sprintf("Every %d Hours", hours)
}

func mark(on bool) string {
	if on {
		return "  ✓"
	}
	return ""
}

func setChecked(m *systray.MenuItem, on bool) {
	if on {
		m.Check()
	} else {
		m.Uncheck()
	}
}

func setEnabled(m *systray.MenuItem, on bool) {
	if on {
		m.Enable()
	} else {
		m.Disable()
	}
}

// Dialogs. Each runs beside the loop so that one left open can't hold up a scheduled backup;
// whatever the answer leads to goes back to the loop.

func (a *App) ask(show func()) {
	if !a.dialog.TryLock() {
		return // one at a time
	}
	go func() {
		defer a.dialog.Unlock()
		show()
	}()
}

// tell waits its turn instead, so an error is never lost.
func (a *App) tell(title, text string) {
	go func() {
		a.dialog.Lock()
		defer a.dialog.Unlock()
		zenity.Error(text, zenity.Title(title))
	}()
}

func (a *App) showProblem() {
	text := a.problems()
	a.ask(func() { zenity.Warning(text, zenity.Title("TabSaver3000")) })
}

func (a *App) backUpClicked() {
	err := a.backUp()
	if errors.Is(err, errLocked) {
		a.ask(func() {
			if zenity.Question("On Windows, Chrome locks its tab files while it's open.\n\nChrome can close, be backed up and reopen with the same tabs. Finish any downloads or unsaved forms first.",
				zenity.Title("Restart Chrome to back up now?"), zenity.OKLabel("Restart Chrome"), zenity.CancelLabel("Wait Until It Closes")) == nil {
				a.do <- a.restartAndBackUp
			}
		})
	} else if err != nil {
		a.tell("Couldn't back up", err.Error())
	}
}

func (a *App) restartAndBackUp() {
	source := a.store().Source
	if err := quitChrome(source); err != nil {
		a.tell("Couldn't back up", err.Error())
		return
	}
	err := a.backUp()
	if openErr := openChrome(source); err == nil {
		err = openErr
	}
	a.wasLocked = false
	if err != nil {
		a.tell("Something went wrong", err.Error())
	}
}

func (a *App) chooseBackup() {
	backups := slices.Clone(a.backups)
	var names []string
	for _, b := range backups {
		names = append(names, b.Date.Format("Monday, January 2, 2006 at 3:04:05 PM"))
	}
	a.ask(func() {
		choice, err := zenity.List("Choose a backup to restore:", names, zenity.Title("TabSaver3000"), zenity.OKLabel("Restore…"))
		if i := slices.Index(names, choice); err == nil && i >= 0 {
			a.confirm(backups[i])
		}
	})
}

func (a *App) confirmRestore(b Backup) { a.ask(func() { a.confirm(b) }) }

func (a *App) confirm(b Backup) {
	text := "This replaces the windows and tabs Chrome has now. They'll be backed up first, so you can switch back.\n\n" +
		"Chrome will close if it's open, then open with the restored tabs. Finish any downloads or unsaved forms first."
	if zenity.Question(text, zenity.Title("Restore tabs from "+friendly(b.Date)+"?"), zenity.OKLabel("Restore"), zenity.CancelLabel("Cancel")) == nil {
		a.do <- func() {
			if err := restoreInChrome(a.store(), b); err != nil {
				a.tell("Couldn't restore", err.Error())
			}
		}
	}
}

func restoreInChrome(s Store, b Backup) error {
	if err := quitChrome(s.Source); err != nil {
		return err
	}
	if _, err := s.restore(b); err != nil {
		return err
	}
	if err := openChrome(s.Source); err != nil {
		return fmt.Errorf("The tabs were restored, but Chrome didn't open: %w", err)
	}
	return nil
}

// Settings

func (a *App) save() {
	if err := a.settings.save(); err != nil {
		a.tell("Couldn't save the settings", err.Error())
	}
}

func (a *App) toggleAutomatic() {
	a.settings.Automatic = !a.settings.Automatic
	a.waiting = false
	a.notBefore = time.Time{}
	a.save()
}

func (a *App) setTimes(times []int) {
	a.settings.Plan.Times = times
	a.settings.Plan = a.settings.Plan.tidy()
	a.save()
}

func (a *App) askTimes() {
	current := a.settings.Plan.timesText()
	a.ask(func() {
		text, err := zenity.Entry("Back up every day at these times, separated by commas:",
			zenity.Title("Backup Times"), zenity.EntryText(current))
		if err != nil {
			return
		}
		times, err := parseTimes(text)
		if err != nil {
			zenity.Error(err.Error(), zenity.Title("Backup Times"))
			return
		}
		a.do <- func() { a.setTimes(times) }
	})
}

func (a *App) askKeep() {
	plan, backups := a.settings.Plan, a.store().list()
	a.ask(func() {
		text, err := zenity.Entry("Keep backups for a number of days, or keep a fixed number of them.\nFor example: 14 days, or 56 backups.",
			zenity.Title("How Much to Keep"), zenity.EntryText(plan.keepText()))
		if err != nil {
			return
		}
		if plan.Keep, plan.Unit, err = parseKeep(text); err != nil {
			zenity.Error(err.Error(), zenity.Title("How Much to Keep"))
			return
		}
		if n := len(plan.expired(backups, time.Now())); n > 0 &&
			zenity.Question(fmt.Sprintf("Backups you have now that will be deleted after the next backup: %d", n),
				zenity.Title("Keep only "+plan.keepText()+"?"), zenity.OKLabel("Keep "+plan.keepText()), zenity.CancelLabel("Cancel")) != nil {
			return
		}
		a.do <- func() {
			a.settings.Plan.Keep, a.settings.Plan.Unit = plan.Keep, plan.Unit
			a.save()
		}
	})
}

func (a *App) toggleSecond() {
	if a.settings.SecondFolder != "" { // copies already made stay where they are
		a.settings.SecondFolder, a.copyProblem = "", ""
		a.save()
		return
	}
	a.ask(func() {
		folder, err := zenity.SelectFile(zenity.Directory(), zenity.Title("Choose a folder for the second copy"))
		if err == nil && folder != "" {
			a.do <- func() {
				a.settings.SecondFolder = folder
				a.save()
				a.copyToSecond()
			}
		}
	})
}

func (a *App) toggleLogin() {
	if err := setOpensAtLogin(!opensAtLogin()); err != nil {
		a.tell("Couldn't change Open at Login", err.Error())
	}
}

func pickIcon(png, ico []byte) []byte {
	if runtime.GOOS == "windows" {
		return ico
	}
	return png
}

var (
	//go:embed assets/tray.png
	trayPNG []byte
	//go:embed assets/tray.ico
	trayICO []byte
	//go:embed assets/warning.png
	warningPNG []byte
	//go:embed assets/warning.ico
	warningICO []byte

	iconNormal  = pickIcon(trayPNG, trayICO)
	iconWarning = pickIcon(warningPNG, warningICO)
)
