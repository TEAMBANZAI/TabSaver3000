package main

import (
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Plan is when to back up and how much to keep. The rules match the Mac app's Plan.swift.
type Plan struct {
	Times []int  `json:"times"` // minutes after midnight, sorted, at least one
	Keep  int    `json:"keep"`
	Unit  string `json:"unit"` // "days" or "backups"
}

const (
	maximumTimes = 24
	maximumKeep  = 9999
	// When keeping by age, never go below this many, so that returning after a long
	// break doesn't wipe out every older backup.
	minimumKept = 4
)

func standardPlan() Plan {
	return Plan{Times: []int{0, 6 * 60, 12 * 60, 18 * 60}, Keep: 14, Unit: "days"}
}

// tidy makes any input safe, so a damaged setting can't stop backups or delete them all.
func (p Plan) tidy() Plan {
	var times []int
	for _, t := range p.Times {
		if t >= 0 && t < 24*60 && !slices.Contains(times, t) {
			times = append(times, t)
		}
	}
	slices.Sort(times)
	if len(times) > maximumTimes {
		times = times[:maximumTimes]
	}
	if len(times) == 0 {
		times = standardPlan().Times
	}
	if p.Unit != "backups" {
		p.Unit = "days"
	}
	return Plan{Times: times, Keep: min(max(p.Keep, 1), maximumKeep), Unit: p.Unit}
}

// expired returns the backups, given newest first, that are past the limit.
func (p Plan) expired(backups []Backup, now time.Time) []Backup {
	if p.Unit == "backups" {
		return backups[min(p.Keep, len(backups)):]
	}
	cutoff := now.Add(-time.Duration(p.Keep) * 24 * time.Hour)
	var old []Backup
	for _, b := range backups[min(minimumKept, len(backups)):] {
		if b.Date.Before(cutoff) {
			old = append(old, b)
		}
	}
	return old
}

func (p Plan) slots(now time.Time) []time.Time {
	var out []time.Time
	for day := -1; day <= 2; day++ {
		for _, t := range p.Times {
			out = append(out, time.Date(now.Year(), now.Month(), now.Day()+day, t/60, t%60, 0, 0, now.Location()))
		}
	}
	return out
}

// currentSlot is the latest scheduled time that has already come.
func (p Plan) currentSlot(now time.Time) time.Time {
	var last time.Time
	for _, s := range p.slots(now) {
		if !s.After(now) {
			last = s
		}
	}
	return last
}

func (p Plan) nextSlot(now time.Time) time.Time {
	for _, s := range p.slots(now) {
		if s.After(now) {
			return s
		}
	}
	return now.Add(24 * time.Hour)
}

func clock(minutes int) string {
	return time.Date(2001, 1, 1, minutes/60, minutes%60, 0, 0, time.UTC).Format("3:04 PM")
}

func (p Plan) timesText() string {
	names := make([]string, len(p.Times))
	for i, t := range p.Times {
		names[i] = clock(t)
	}
	return strings.Join(names, ", ")
}

func (p Plan) keepText() string {
	if p.Keep == 1 {
		return "1 " + strings.TrimSuffix(p.Unit, "s")
	}
	return fmt.Sprintf("%d %s", p.Keep, p.Unit)
}

func everyHours(hours int) []int {
	var times []int
	for t := 0; t < 24*60; t += hours * 60 {
		times = append(times, t)
	}
	return times
}

// parseTimes reads a list such as "9:30 AM, 18:00, 11pm".
func parseTimes(text string) ([]int, error) {
	var times []int
	for _, part := range strings.Split(text, ",") {
		part = strings.ToUpper(strings.Join(strings.Fields(part), ""))
		if part == "" {
			continue
		}
		found := false
		for _, layout := range []string{"15:04", "3:04PM", "3PM"} {
			if t, err := time.Parse(layout, part); err == nil {
				times, found = append(times, t.Hour()*60+t.Minute()), true
				break
			}
		}
		if !found {
			return nil, fmt.Errorf("“%s” isn't a time. Use times like 9:30 AM or 18:00, separated by commas.", part)
		}
	}
	if len(times) == 0 {
		return nil, errors.New("Enter at least one time.")
	}
	if len(times) > maximumTimes {
		return nil, fmt.Errorf("Enter no more than %d times.", maximumTimes)
	}
	return times, nil
}

var keepPattern = regexp.MustCompile(`^\s*(\d{1,4})\s*(day|backup)s?\s*$`)

// parseKeep reads "14 days" or "56 backups".
func parseKeep(text string) (int, string, error) {
	m := keepPattern.FindStringSubmatch(strings.ToLower(text))
	if m != nil {
		if n, _ := strconv.Atoi(m[1]); n > 0 {
			return n, m[2] + "s", nil
		}
	}
	return 0, "", errors.New("Enter a number of days or backups, like “14 days” or “56 backups”.")
}
