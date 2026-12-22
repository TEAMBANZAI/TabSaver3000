//go:build !windows

package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

// chromePID reads Chrome's own lock, a link named like "hostname-1234". 0 means not running.
func chromePID(sessions string) int {
	target, err := os.Readlink(filepath.Join(userData(sessions), "SingletonLock"))
	if err != nil {
		return 0
	}
	pid, err := strconv.Atoi(target[strings.LastIndex(target, "-")+1:])
	if err != nil || pid <= 1 || errors.Is(syscall.Kill(pid, 0), syscall.ESRCH) {
		return 0
	}
	// After a crash the lock stays behind and its number may now belong to another program.
	if name, err := os.ReadFile(fmt.Sprintf("/proc/%d/comm", pid)); err == nil && !strings.Contains(string(name), "chrom") {
		return 0
	}
	return pid
}

func chromeRunning(sessions string) bool { return chromePID(sessions) != 0 }

func askChromeToQuit(sessions string) error {
	if pid := chromePID(sessions); pid != 0 {
		return syscall.Kill(pid, syscall.SIGTERM)
	}
	return nil
}

func chromePath() (string, error) {
	for _, name := range []string{"google-chrome-stable", "google-chrome"} {
		if path, err := exec.LookPath(name); err == nil {
			return path, nil
		}
	}
	return "", errors.New("Google Chrome isn't installed")
}

func autostartFile() string {
	return filepath.Join(envOr("XDG_CONFIG_HOME", filepath.Join(home(), ".config")), "autostart", "tabsaver3000.desktop")
}

func opensAtLogin() bool { return exists(autostartFile()) }

func setOpensAtLogin(on bool) error {
	if !on {
		if err := os.Remove(autostartFile()); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(autostartFile()), 0o755); err != nil {
		return err
	}
	// Quoting rules for Exec lines in desktop entries.
	quoted := strings.NewReplacer(`\`, `\\\\`, `"`, `\\"`, "`", "\\\\`", `$`, `\\$`, `%`, `%%`).Replace(self)
	entry := "[Desktop Entry]\nType=Application\nName=TabSaver3000\nComment=Backs up Chrome tabs\nExec=\"" + quoted + "\"\nTerminal=false\n"
	return os.WriteFile(autostartFile(), []byte(entry), 0o644)
}

var instanceLock *os.File // kept open, and so locked, until the program ends

func onlyInstance() bool {
	if os.MkdirAll(configFolder(), 0o700) != nil {
		return true
	}
	f, err := os.OpenFile(filepath.Join(configFolder(), "running.lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return true
	}
	instanceLock = f
	return syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) == nil
}

func openFolder(path string) error { return exec.Command("xdg-open", path).Start() }
