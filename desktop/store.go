package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"syscall"
	"time"
)

const (
	folderFormat     = "2006-01-02 15.04.05"
	partialPrefix    = ".partial-"
	copiesFolderName = "TabSaver3000 Backups"
	// Newer versions of Chrome also keep an encrypted copy of the session here, next to
	// Sessions, and reopen tabs from this one.
	encryptedName = "Sessions_Encrypted"
)

var (
	errNoSessionFiles = errors.New("No Chrome session files were found")
	errLocked         = errors.New("Chrome is open and has its tab files locked")
)

type Backup struct {
	Path  string
	Date  time.Time
	Files int
	Bytes int64
}

func (b Backup) Name() string { return filepath.Base(b.Path) }

// Store copies Chrome's Sessions folder into dated folders and back again. File names are
// never changed. The behavior and folder layout match the Mac app's BackupStore.swift.
type Store struct {
	Source string
	Root   string
	Plan   Plan
	Now    func() time.Time
}

// place is where the two halves of a session live, in Chrome's profile or in a backup.
type place struct{ plain, encrypted string }

func (s Store) chrome() place {
	return place{s.Source, filepath.Join(filepath.Dir(s.Source), encryptedName)}
}

func backupPlace(path string) place { return place{path, filepath.Join(path, encryptedName)} }

// files lists both halves. Either may be missing.
func (p place) files() (plain, encrypted []string, err error) {
	if plain, err = sessionFiles(p.plain); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, nil, err
	}
	if encrypted, err = sessionFiles(p.encrypted); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, nil, err
	}
	return plain, encrypted, nil
}

func (s Store) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

// list returns all backups, newest first.
func (s Store) list() []Backup {
	entries, _ := os.ReadDir(s.Root)
	var out []Backup
	for _, e := range entries {
		date, err := time.ParseInLocation(folderFormat, e.Name(), time.Local)
		if err != nil {
			continue
		}
		path := filepath.Join(s.Root, e.Name())
		plain, encrypted, err := backupPlace(path).files()
		if err != nil || !e.IsDir() {
			continue
		}
		files := append(plain, encrypted...)
		b := Backup{Path: path, Date: date, Files: len(files)}
		for _, f := range files {
			if info, err := os.Stat(f); err == nil {
				b.Bytes += info.Size()
			}
		}
		out = append(out, b)
	}
	slices.SortFunc(out, func(a, b Backup) int { return b.Date.Compare(a.Date) })
	return out
}

// listWith adds any backups that only exist in the second folder.
func (s Store) listWith(folder string) []Backup {
	all := s.list()
	if folder == "" {
		return all
	}
	have := map[string]bool{}
	for _, b := range all {
		have[b.Name()] = true
	}
	for _, b := range s.copiesIn(folder).list() {
		if !have[b.Name()] {
			all = append(all, b)
		}
	}
	slices.SortFunc(all, func(a, b Backup) int { return b.Date.Compare(a.Date) })
	return all
}

func sessionFiles(folder string) ([]string, error) {
	entries, err := os.ReadDir(folder)
	if err != nil {
		return nil, err
	}
	var files []string
	for _, e := range entries {
		if e.Type().IsRegular() && !strings.HasPrefix(e.Name(), ".") {
			files = append(files, filepath.Join(folder, e.Name()))
		}
	}
	return files, nil
}

// locked reports whether Chrome is holding any session file. Only Windows does this.
func (s Store) locked() bool {
	plain, encrypted, _ := s.chrome().files()
	return anyLocked(append(plain, encrypted...))
}

func anyLocked(files []string) bool {
	if runtime.GOOS != "windows" {
		return false
	}
	for _, f := range files {
		h, err := os.Open(f)
		if err != nil {
			if isLockError(err) {
				return true
			}
			continue
		}
		h.Close()
	}
	return false
}

func isLockError(err error) bool {
	const sharingViolation, lockViolation = syscall.Errno(32), syscall.Errno(33)
	return runtime.GOOS == "windows" && (errors.Is(err, sharingViolation) || errors.Is(err, lockViolation))
}

// backUp makes one backup. It returns errLocked, and saves nothing, if the current session
// can't be read: a backup without it would look complete but miss the open tabs.
func (s Store) backUp(prune bool) (Backup, error) {
	if err := os.MkdirAll(s.Root, 0o700); err != nil {
		return Backup{}, err
	}
	s.removeStalePartials()
	partial, err := os.MkdirTemp(s.Root, partialPrefix)
	if err != nil {
		return Backup{}, err
	}
	defer os.RemoveAll(partial)

	// Chrome may swap a file out mid-copy, so start over if one vanishes.
	for attempt := 1; ; attempt++ {
		err = copySession(s.chrome(), backupPlace(partial))
		if err == nil {
			break
		}
		if !errors.Is(err, os.ErrNotExist) || attempt == 3 {
			return Backup{}, err
		}
		time.Sleep(500 * time.Millisecond)
	}

	// The folder only gets its dated name once the copy is complete.
	date := s.now()
	final := filepath.Join(s.Root, date.Format(folderFormat))
	for exists(final) {
		date = date.Add(time.Second)
		final = filepath.Join(s.Root, date.Format(folderFormat))
	}
	if err := rename(partial, final); err != nil {
		return Backup{}, err
	}
	if prune {
		s.prune()
	}
	for _, b := range s.list() {
		if b.Path == final {
			return b, nil
		}
	}
	return Backup{}, fmt.Errorf("The new backup %s couldn't be read back", filepath.Base(final))
}

func copySession(from, to place) error {
	plain, encrypted, err := from.files()
	if err != nil {
		return err
	}
	all := slices.Concat(plain, encrypted)
	if !slices.ContainsFunc(all, func(f string) bool { return strings.HasPrefix(filepath.Base(f), "Session_") }) {
		return fmt.Errorf("%w in %s", errNoSessionFiles, from.plain)
	}
	if anyLocked(all) {
		return errLocked
	}
	copyInto := func(folder string, files []string) error {
		if err := os.Mkdir(folder, 0o700); err != nil {
			return err
		}
		for _, f := range files {
			if err := copyFile(f, filepath.Join(folder, filepath.Base(f))); err != nil {
				if isLockError(err) {
					return errLocked
				}
				return err
			}
		}
		return nil
	}
	if err := errors.Join(os.RemoveAll(to.encrypted), os.RemoveAll(to.plain)); err != nil {
		return err
	}
	if err := copyInto(to.plain, plain); err != nil || len(encrypted) == 0 {
		return err
	}
	return copyInto(to.encrypted, encrypted)
}

func copyFile(from, to string) (err error) {
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	info, err := in.Stat()
	if err != nil {
		return err
	}
	out, err := os.OpenFile(to, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	_, err = io.Copy(out, in)
	if closeErr := out.Close(); err == nil {
		err = closeErr
	}
	if err == nil {
		os.Chtimes(to, info.ModTime(), info.ModTime()) // cosmetic, so a failure doesn't matter
	}
	return err
}

func (s Store) prune() {
	for _, old := range s.Plan.expired(s.list(), s.now()) {
		os.RemoveAll(old.Path)
	}
}

func (s Store) removeStalePartials() {
	entries, _ := os.ReadDir(s.Root)
	for _, e := range entries {
		if info, err := e.Info(); err == nil && strings.HasPrefix(e.Name(), partialPrefix) &&
			time.Since(info.ModTime()) > time.Hour {
			os.RemoveAll(filepath.Join(s.Root, e.Name()))
		}
	}
}

// copiesIn keeps copies in their own subfolder, so pruning can't touch anything else there.
func (s Store) copiesIn(folder string) Store {
	root := folder
	if filepath.Base(folder) != copiesFolderName {
		root = filepath.Join(folder, copiesFolderName)
	}
	return Store{Source: s.Source, Root: root, Plan: s.Plan, Now: s.Now}
}

// copyAll copies every backup the folder doesn't have yet, then applies the same limit there.
func (s Store) copyAll(folder string) error {
	// Never create the chosen folder: if its drive is unplugged, that would fill up the wrong disk.
	if info, err := os.Stat(folder); err != nil || !info.IsDir() {
		return fmt.Errorf("%s can't be found. If it's on an external or network drive, connect it. Copying will catch up by itself", folder)
	}
	target := s.copiesIn(folder)
	if err := os.MkdirAll(target.Root, 0o755); err != nil {
		return err
	}
	target.removeStalePartials()
	for _, b := range s.list() {
		final := filepath.Join(target.Root, b.Name())
		if exists(final) {
			continue
		}
		partial, err := os.MkdirTemp(target.Root, partialPrefix)
		if err != nil {
			return err
		}
		err = copySession(backupPlace(b.Path), backupPlace(partial))
		if err == nil {
			err = rename(partial, final)
		}
		os.RemoveAll(partial)
		if err != nil && !errors.Is(err, errNoSessionFiles) && !exists(final) {
			return err
		}
	}
	target.prune()
	return nil
}

// restore replaces Chrome's session with the backup. Chrome must not be running. It first
// backs up the session being replaced, if there is one. A backup made before Chrome had an
// encrypted copy removes that copy, or Chrome would reopen it instead of the restored tabs.
func (s Store) restore(b Backup) (safety *Backup, err error) {
	live := s.chrome()
	staged := place{live.plain + ".tabsaver-new", live.encrypted + ".tabsaver-new"}
	previous := place{live.plain + ".tabsaver-old", live.encrypted + ".tabsaver-old"}
	defer os.RemoveAll(staged.plain)
	defer os.RemoveAll(staged.encrypted)

	if err := copySession(backupPlace(b.Path), staged); err != nil {
		return nil, fmt.Errorf("The backup %s can't be used: %w", b.Name(), err)
	}
	if made, err := s.backUp(false); err == nil {
		safety = &made
	} else if !errors.Is(err, errNoSessionFiles) {
		return nil, err
	}
	if err := errors.Join(os.RemoveAll(previous.plain), os.RemoveAll(previous.encrypted)); err != nil {
		return safety, err
	}

	var undo []func() error
	move := func(from, to string) error {
		if !exists(from) {
			return nil
		}
		if err := rename(from, to); err != nil {
			return err
		}
		undo = append(undo, func() error { return rename(to, from) })
		return nil
	}
	for _, m := range [][2]string{
		{live.plain, previous.plain}, {live.encrypted, previous.encrypted},
		{staged.plain, live.plain}, {staged.encrypted, live.encrypted},
	} {
		if err := move(m[0], m[1]); err != nil {
			for _, back := range slices.Backward(undo) {
				if back() != nil {
					return safety, fmt.Errorf("The restore was interrupted. Your previous session files are safe in %s", filepath.Dir(previous.plain))
				}
			}
			return safety, err
		}
	}
	os.RemoveAll(previous.plain)
	os.RemoveAll(previous.encrypted)
	return safety, nil
}

func exists(path string) bool {
	_, err := os.Lstat(path)
	return err == nil
}

// rename retries for a moment, because virus scanners on Windows briefly hold new files.
func rename(from, to string) error {
	for attempt := 1; ; attempt++ {
		err := os.Rename(from, to)
		if err == nil || runtime.GOOS != "windows" || attempt == 10 || errors.Is(err, os.ErrNotExist) {
			return err
		}
		time.Sleep(200 * time.Millisecond)
	}
}
