//go:build chrome

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

// explain lists the files in the profile that mention each test page.
func explain(t *testing.T, profile string) {
	filepath.WalkDir(profile, func(path string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		data, _ := os.ReadFile(path)
		found := ""
		for _, name := range []string{"a", "b", "c", "d"} {
			if strings.Contains(string(data), "/"+name+".html") {
				found += name
			}
		}
		rel, _ := filepath.Rel(profile, path)
		if found != "" || strings.Contains(path, "Sessions") {
			info, _ := os.Stat(path)
			t.Logf("  %-60s %7d bytes %s  mentions %q", rel, len(data), info.ModTime().Format("15:04:05"), found)
		}
		return nil
	})
	prefs, _ := os.ReadFile(filepath.Join(profile, "Default", "Preferences"))
	var p map[string]any
	json.Unmarshal(prefs, &p)
	prof, _ := p["profile"].(map[string]any)
	t.Logf("  exit_type %v, session %v, sessions %v", prof["exit_type"], p["session"], p["sessions"])
}

// Drives a real Chrome on a throwaway profile. Run with: go test -tags chrome -run Chrome
func TestChromeRoundTrip(t *testing.T) {
	base := t.TempDir()
	t.Setenv("TABSAVER_SOURCE", filepath.Join(base, "profile", "Default", "Sessions"))
	t.Setenv("TABSAVER_BACKUPS", filepath.Join(base, "Backups"))
	t.Setenv("TABSAVER_CONFIG", filepath.Join(base, "config"))
	extraChromeArgs = []string{"--remote-debugging-port=9333", "--no-first-run", "--no-default-browser-check", "--password-store=basic", "--no-sandbox"}
	s := loadSettings().store()

	page := func(name string) string {
		path := filepath.Join(base, name+".html")
		os.WriteFile(path, []byte("<title>"+name+"</title>"), 0o644)
		return "file:///" + strings.TrimPrefix(filepath.ToSlash(path), "/")
	}
	open := func(args ...string) {
		path := must[string](t)(chromePath())
		cmd := exec.Command(path, append(append(slices.Clone(extraChromeArgs), "--user-data-dir="+userData(s.Source)), args...)...)
		if err := cmd.Start(); err != nil {
			t.Fatal(err)
		}
		go cmd.Wait()
	}
	tabs := func() string {
		resp, err := http.Get("http://127.0.0.1:9333/json/list")
		if err != nil {
			return "no answer"
		}
		defer resp.Body.Close()
		var list []struct{ Type, URL string }
		json.NewDecoder(resp.Body).Decode(&list)
		var out []string
		for _, p := range list {
			if name := strings.TrimSuffix(filepath.Base(p.URL), ".html"); p.Type == "page" && strings.HasPrefix(p.URL, "file:") {
				out = append(out, name)
			}
		}
		slices.Sort(out)
		return strings.Join(out, " ")
	}
	expect := func(want, when string) {
		t.Helper()
		got := ""
		for range 40 {
			if got = tabs(); got == want {
				t.Logf("%s: %s", when, got)
				time.Sleep(4 * time.Second) // Chrome saves its session every few seconds
				return
			}
			time.Sleep(500 * time.Millisecond)
		}
		explain(t, userData(s.Source))
		t.Fatalf("%s: got %q, want %q", when, got, want)
	}
	quit := func() {
		t.Helper()
		if err := quitChrome(s.Source); err != nil {
			t.Fatal(err)
		}
	}
	defer quitChrome(s.Source)

	if runtime.GOOS == "darwin" { // a second launch isn't passed on to the first there
		open(page("a"), page("b"), page("c"))
	} else {
		open(page("a"), page("b"))
		expect("a b", "first window")
		open("--new-window", page("c"))
	}
	expect("a b c", "all windows")
	check(t, chromeRunning(s.Source), "Chrome is seen as running")

	first, err := s.backUp(true)
	if runtime.GOOS == "windows" {
		check(t, errors.Is(err, errLocked) && len(s.list()) == 0, fmt.Sprint("Windows: refuses an incomplete backup while Chrome is open: ", err))
		quit()
		first, err = s.backUp(true)
	}
	if err != nil {
		t.Fatal(err)
	}
	quit()
	check(t, !chromeRunning(s.Source), "Chrome is seen as closed")

	open(page("d"))
	expect("d", "later session")
	if err := restoreInChrome(s, first); err != nil { // closes and reopens Chrome itself
		t.Fatal(err)
	}
	expect("a b c", "after restoring, both windows")
	safety := s.list()[0]
	check(t, safety.Path != first.Path, "the replaced session was backed up")
	if err := restoreInChrome(s, safety); err != nil {
		t.Fatal(err)
	}
	expect("d", "after undoing")

	encrypted := filepath.Join(first.Path, encryptedName)
	t.Logf("this Chrome keeps an encrypted copy: %v", exists(encrypted))
	os.RemoveAll(encrypted)
	if err := restoreInChrome(s, first); err != nil {
		t.Fatal(err)
	}
	expect("a b c", "restoring a backup from before Chrome had one")
	quit()
}
