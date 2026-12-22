package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const runKey = `Software\Microsoft\Windows\CurrentVersion\Run`

// Chrome holds this file for as long as it runs, and Windows deletes it when Chrome ends.
func chromeLock(sessions string) string { return filepath.Join(userData(sessions), "lockfile") }

func chromeRunning(sessions string) bool { return exists(chromeLock(sessions)) }

// askChromeToQuit uses Windows' Restart Manager, the same way installers close programs.
// Closing Chrome's windows one by one instead would make it forget all but the last.
func askChromeToQuit(sessions string) error {
	dll := windows.NewLazySystemDLL("rstrtmgr.dll")
	call := func(name string, args ...uintptr) error {
		p := dll.NewProc(name)
		if err := p.Find(); err != nil {
			return err
		}
		if code, _, _ := p.Call(args...); code != 0 {
			return fmt.Errorf("%s: %w", name, windows.Errno(code))
		}
		return nil
	}
	var session uint32
	var key [33]uint16
	if err := call("RmStartSession", uintptr(unsafe.Pointer(&session)), 0, uintptr(unsafe.Pointer(&key[0]))); err != nil {
		return err
	}
	defer call("RmEndSession", uintptr(session))
	file, err := windows.UTF16PtrFromString(chromeLock(sessions))
	if err != nil {
		return err
	}
	files := []*uint16{file}
	if err := call("RmRegisterResources", uintptr(session), 1, uintptr(unsafe.Pointer(&files[0])), 0, 0, 0, 0); err != nil {
		return err
	}
	return call("RmShutdown", uintptr(session), 0, 0) // 0: never force
}

func chromePath() (string, error) {
	for _, root := range []registry.Key{registry.CURRENT_USER, registry.LOCAL_MACHINE} {
		k, err := registry.OpenKey(root, `SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe`, registry.QUERY_VALUE)
		if err != nil {
			continue
		}
		path, _, err := k.GetStringValue("")
		k.Close()
		if err == nil && exists(path) {
			return path, nil
		}
	}
	return "", errors.New("Google Chrome isn't installed")
}

func loginName() string { return envOr("TABSAVER_LOGIN_NAME", "TabSaver3000") }

func opensAtLogin() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	_, _, err = k.GetStringValue(loginName())
	return err == nil
}

func setOpensAtLogin(on bool) error {
	k, _, err := registry.CreateKey(registry.CURRENT_USER, runKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()
	if !on {
		if err := k.DeleteValue(loginName()); err != nil && !errors.Is(err, registry.ErrNotExist) {
			return err
		}
		return nil
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	return k.SetStringValue(loginName(), `"`+self+`"`)
}

// onlyInstance holds a named mutex until the program ends.
func onlyInstance() bool {
	name, _ := windows.UTF16PtrFromString(`Local\` + loginName())
	_, err := windows.CreateMutex(nil, false, name)
	return !errors.Is(err, windows.ERROR_ALREADY_EXISTS)
}

// Explorer reports failure even when it works, so only starting it is checked.
func openFolder(path string) error { return exec.Command("explorer.exe", path).Start() }
