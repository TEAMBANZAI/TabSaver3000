package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"time"
)

var errChromeStayedOpen = errors.New("Chrome didn't close, so nothing was changed. It may be waiting for an answer about a download or an unsaved page. Close it yourself, then try again")

// extraChromeArgs is only set by tests.
var extraChromeArgs []string

// userData is Chrome's folder two levels above Sessions.
func userData(sessions string) string { return filepath.Dir(filepath.Dir(sessions)) }

// quitChrome asks Chrome to close all its windows as if the computer were shutting down, which
// keeps every window in the saved session. It never kills Chrome.
func quitChrome(sessions string) error {
	if !chromeRunning(sessions) {
		return nil
	}
	if err := askChromeToQuit(sessions); err != nil {
		return errors.Join(errChromeStayedOpen, err)
	}
	for deadline := time.Now().Add(30 * time.Second); time.Now().Before(deadline); time.Sleep(250 * time.Millisecond) {
		if !chromeRunning(sessions) {
			return nil
		}
	}
	return errChromeStayedOpen
}

// openChrome opens Chrome with its last tabs, whatever its "On startup" setting says.
func openChrome(sessions string) error {
	path, err := chromePath()
	if err != nil {
		return err
	}
	args := append([]string{"--restore-last-session"}, extraChromeArgs...)
	if os.Getenv("TABSAVER_SOURCE") != "" {
		args = append(args, "--user-data-dir="+userData(sessions))
	}
	cmd := exec.Command(path, args...)
	if err := cmd.Start(); err != nil {
		return err
	}
	go cmd.Wait()
	return nil
}
