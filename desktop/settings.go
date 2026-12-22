package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
)

type Settings struct {
	Plan          Plan   `json:"plan"`
	Automatic     bool   `json:"automatic"`
	SecondFolder  string `json:"secondFolder,omitempty"`
	LoginWasSetUp bool   `json:"loginWasSetUp"`
}

// Standard locations. The TABSAVER_ environment overrides exist for testing.

func home() string {
	h, _ := os.UserHomeDir()
	return h
}

func envOr(name, fallback string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return fallback
}

func dataFolder() string {
	if runtime.GOOS == "windows" {
		return filepath.Join(envOr("LOCALAPPDATA", filepath.Join(home(), "AppData", "Local")), "TabSaver3000")
	}
	return filepath.Join(envOr("XDG_DATA_HOME", filepath.Join(home(), ".local", "share")), "TabSaver3000")
}

func configFolder() string {
	if v := os.Getenv("TABSAVER_CONFIG"); v != "" {
		return v
	}
	base, err := os.UserConfigDir()
	if err != nil {
		base = filepath.Join(home(), ".config")
	}
	return filepath.Join(base, "TabSaver3000")
}

func chromeSessions() string {
	if v := os.Getenv("TABSAVER_SOURCE"); v != "" {
		return v
	}
	if runtime.GOOS == "windows" {
		return filepath.Join(envOr("LOCALAPPDATA", filepath.Join(home(), "AppData", "Local")),
			"Google", "Chrome", "User Data", "Default", "Sessions")
	}
	return filepath.Join(envOr("XDG_CONFIG_HOME", filepath.Join(home(), ".config")), "google-chrome", "Default", "Sessions")
}

func (s Settings) store() Store {
	return Store{Source: chromeSessions(), Root: envOr("TABSAVER_BACKUPS", filepath.Join(dataFolder(), "Backups")), Plan: s.Plan}
}

func loadSettings() Settings {
	s := Settings{Plan: standardPlan(), Automatic: true}
	if data, err := os.ReadFile(filepath.Join(configFolder(), "settings.json")); err == nil {
		if json.Unmarshal(data, &s) != nil {
			s = Settings{Plan: standardPlan(), Automatic: true}
		}
	}
	s.Plan = s.Plan.tidy()
	return s
}

func (s Settings) save() error {
	if err := os.MkdirAll(configFolder(), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	path := filepath.Join(configFolder(), "settings.json")
	if err := os.WriteFile(path+".new", data, 0o600); err != nil {
		return err
	}
	return rename(path+".new", path)
}
