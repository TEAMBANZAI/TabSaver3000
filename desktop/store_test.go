package main

import (
	"maps"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

var (
	sessionA = map[string]string{"Session_1": "a", "Tabs_1": "ta"}
	sessionB = map[string]string{"Session_2": "b", "Session_3": "bb", "Tabs_2": "tb"}
)

func at(s string) time.Time {
	t, err := time.ParseInLocation(folderFormat, s, time.Local)
	if err != nil {
		panic(err)
	}
	return t
}

func write(t *testing.T, dir string, files map[string]string) {
	t.Helper()
	os.RemoveAll(dir)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	for name, text := range files {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

func contents(dir string) map[string]string {
	out := map[string]string{}
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		data, _ := os.ReadFile(filepath.Join(dir, e.Name()))
		out[e.Name()] = string(data)
	}
	return out
}

func names(dir string) []string { return slices.Sorted(maps.Keys(contents(dir))) }

func check(t *testing.T, ok bool, what string) {
	t.Helper()
	if !ok {
		t.Error(what)
	}
}

func must[T any](t *testing.T) func(T, error) T {
	return func(v T, err error) T {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
		return v
	}
}

func fresh(t *testing.T, plan Plan, now *time.Time) Store {
	base := t.TempDir()
	s := Store{Source: filepath.Join(base, "Default", "Sessions"), Root: filepath.Join(base, "Backups"), Plan: plan,
		Now: func() time.Time { return *now }}
	os.MkdirAll(filepath.Dir(s.Source), 0o755)
	return s
}

func TestBackUp(t *testing.T) {
	now := at("2026-12-21 13.00.00")
	s := fresh(t, standardPlan(), &now)
	_, err := s.backUp(true)
	check(t, err != nil, "missing Sessions folder is an error")
	write(t, s.Source, nil)
	_, err = s.backUp(true)
	check(t, err != nil && len(names(s.Root)) == 0, "an empty Sessions folder is an error and leaves nothing behind")
	write(t, s.Source, map[string]string{"Session_1": "a", "Tabs_1": "ta", ".hidden": "x"})
	b := must[Backup](t)(s.backUp(true))
	check(t, b.Name() == "2026-12-21 13.00.00", "folder is named by date and time")
	check(t, maps.Equal(contents(b.Path), sessionA), "file names and contents are unchanged")
	b2 := must[Backup](t)(s.backUp(true))
	check(t, b2.Path != b.Path && len(s.list()) == 2, "a second backup in the same second gets its own folder")
}

func TestPlan(t *testing.T) {
	p := Plan{Times: []int{22*60 + 15, 9*60 + 30, 9*60 + 30, -5, 1440}, Keep: 3, Unit: "backups"}.tidy()
	check(t, slices.Equal(p.Times, []int{570, 1335}), "times are sorted, unique and valid")
	check(t, p.currentSlot(at("2026-12-21 09.29.59")).Equal(at("2026-12-20 22.15.00")), "yesterday's last time counts")
	check(t, p.currentSlot(at("2026-12-21 09.30.00")).Equal(at("2026-12-21 09.30.00")), "a slot starts on the minute")
	check(t, p.nextSlot(at("2026-12-31 23.00.00")).Equal(at("2027-01-01 09.30.00")), "next time crosses a year end")
	bad := Plan{Unit: "junk"}.tidy()
	check(t, slices.Equal(bad.Times, standardPlan().Times) && bad.Keep == 1 && bad.Unit == "days", "nonsense falls back safely")

	times, err := parseTimes(" 9:30 am, 18:00 ,11PM,")
	check(t, err == nil && slices.Equal(times, []int{570, 1080, 1380}), "typed times are understood")
	for _, text := range []string{"", "25:00", "noon"} {
		_, err := parseTimes(text)
		check(t, err != nil, "refuses the times "+text)
	}
	n, unit, err := parseKeep("56 Backups")
	check(t, err == nil && n == 56 && unit == "backups", "typed amounts are understood")
	for _, text := range []string{"", "0 days", "14", "-3 days", "99999 days"} {
		_, _, err := parseKeep(text)
		check(t, err != nil, "refuses to keep "+text)
	}
}

func TestRetention(t *testing.T) {
	now := at("2026-11-01 00.00.00")
	s := fresh(t, standardPlan(), &now)
	folder := filepath.Join(t.TempDir(), "second")
	write(t, folder, map[string]string{"2026-01-01 00.00.00": "mine"})
	write(t, s.Source, sessionA)
	for range 20 * 4 {
		now = now.Add(6 * time.Hour)
		must[Backup](t)(s.backUp(true))
		if err := s.copyAll(folder); err != nil {
			t.Fatal(err)
		}
	}
	check(t, len(s.list()) == 57 && now.Sub(s.list()[56].Date) == 14*24*time.Hour, "keeps exactly 14 days")
	check(t, slices.Equal(names(filepath.Join(folder, copiesFolderName)), names(s.Root)), "same limit in the second folder")
	check(t, len(names(folder)) == 2, "nothing else in the second folder is touched")
	now = now.Add(60 * 24 * time.Hour)
	must[Backup](t)(s.backUp(true))
	check(t, len(s.list()) == minimumKept, "the newest few survive a long break")

	s.Plan = Plan{Times: []int{0}, Keep: 2, Unit: "backups"}
	must[Backup](t)(s.backUp(true))
	check(t, len(s.list()) == 2, "keeps exactly the chosen number")
}

func TestSecondFolder(t *testing.T) {
	now := at("2026-12-01 00.00.00")
	s := fresh(t, standardPlan(), &now)
	write(t, s.Source, sessionA)
	must[Backup](t)(s.backUp(true))
	folder := filepath.Join(t.TempDir(), "away")
	check(t, s.copyAll(folder) != nil && !exists(folder), "a missing folder is an error and isn't created")
	os.Mkdir(folder, 0o755)
	now = now.Add(time.Hour)
	must[Backup](t)(s.backUp(true))
	check(t, s.copyAll(folder) == nil && len(s.copiesIn(folder).list()) == 2, "catches up on backups it missed")
	check(t, s.copyAll(filepath.Join(folder, copiesFolderName)) == nil && len(names(folder)) == 1, "doesn't nest")
	check(t, len(s.listWith(folder)) == 2, "backups in both places are listed once")
	os.RemoveAll(s.Root)
	check(t, len(s.listWith(folder)) == 2, "copies are listed if the main folder is lost")
}

func TestRestore(t *testing.T) {
	now := at("2026-12-01 00.00.00")
	s := fresh(t, standardPlan(), &now)
	write(t, s.Source, sessionA)
	old := must[Backup](t)(s.backUp(true))
	write(t, s.Source, sessionB)
	now = at("2026-12-21 13.00.00")
	safety := must[*Backup](t)(s.restore(old))
	check(t, maps.Equal(contents(s.Source), sessionA), "Sessions matches the backup exactly")
	check(t, safety != nil && maps.Equal(contents(safety.Path), sessionB), "the replaced session was backed up")
	check(t, exists(old.Path), "restoring an old backup doesn't delete it")
	check(t, slices.Equal(names(filepath.Dir(s.Source)), []string{"Sessions"}), "nothing is left in the Chrome profile")
	empty := filepath.Join(s.Root, "2026-12-02 00.00.00")
	os.Mkdir(empty, 0o755)
	_, err := s.restore(Backup{Path: empty})
	check(t, err != nil && maps.Equal(contents(s.Source), sessionA), "an empty backup is refused")
	os.RemoveAll(s.Source)
	_, err = s.restore(old)
	check(t, err == nil && maps.Equal(contents(s.Source), sessionA), "works when Sessions is missing")
}

func TestSettings(t *testing.T) {
	t.Setenv("TABSAVER_CONFIG", filepath.Join(t.TempDir(), "config"))
	s := loadSettings()
	check(t, s.Automatic && s.Plan.Keep == 14 && len(s.Plan.Times) == 4, "defaults")
	s.Automatic, s.SecondFolder, s.Plan = false, "/somewhere", Plan{Times: []int{5}, Keep: 3, Unit: "backups"}
	if err := s.save(); err != nil {
		t.Fatal(err)
	}
	got := loadSettings()
	check(t, !got.Automatic && got.SecondFolder == "/somewhere" && got.Plan.Times[0] == 5 && got.Plan.Unit == "backups", "round trip")
	os.WriteFile(filepath.Join(configFolder(), "settings.json"), []byte("{oops"), 0o600)
	check(t, loadSettings().Automatic, "a damaged file falls back to defaults")
}

func TestEncryptedCopy(t *testing.T) {
	now := at("2026-12-01 00.00.00")
	s := fresh(t, standardPlan(), &now)
	encrypted := s.chrome().encrypted
	write(t, s.Source, sessionA)
	old := must[Backup](t)(s.backUp(true)) // from before Chrome had the encrypted folder
	write(t, encrypted, map[string]string{"Session_9": "secret"})
	now = now.Add(time.Hour)
	both := must[Backup](t)(s.backUp(true))
	check(t, both.Files == 3 && contents(filepath.Join(both.Path, encryptedName))["Session_9"] == "secret", "both folders are backed up")
	folder := t.TempDir()
	check(t, s.copyAll(folder) == nil && s.copiesIn(folder).list()[0].Files == 3, "and copied to the second folder")

	must[*Backup](t)(s.restore(old))
	check(t, maps.Equal(contents(s.Source), sessionA) && !exists(encrypted), "an older backup removes the newer encrypted copy")
	must[*Backup](t)(s.restore(both))
	check(t, contents(encrypted)["Session_9"] == "secret" && maps.Equal(contents(s.Source), sessionA), "both folders are restored")
	check(t, slices.Equal(names(filepath.Dir(s.Source)), []string{"Sessions", encryptedName}), "nothing else is left behind")

	os.RemoveAll(s.Source)
	now = now.Add(time.Hour)
	only := must[Backup](t)(s.backUp(true))
	check(t, only.Files == 1, "works if Chrome ever keeps only the encrypted folder")
}
