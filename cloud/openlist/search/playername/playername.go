// Package playername lets the player show and open objects whose provider names hold a slash.
//
// 115 allows "/" and "\" inside a name ("港/台.iso"). The player addresses everything by path, so
// such a row could not be listed at all. Drivers hand out the full-width form of these two
// characters instead, the usual substitute in file names and one every CJK font can draw.
// Names read from the provider pass through Safe before they are compared with a player path.
package playername

import (
	"strings"
	"unicode/utf8"
)

const standIns = "／＼"

var safe = strings.NewReplacer("/", "／", "\\", "＼")

// Safe returns the name the player uses for a provider name.
func Safe(name string) string { return safe.Replace(name) }

// Replaced reports whether a player name or path may stand for a provider name with a slash.
func Replaced(value string) bool { return strings.ContainsAny(value, standIns) }

// SearchText is what to ask the provider's search for. It cannot be told which slash a stand-in
// was, so it gets the longest part between them; callers filter the rows by the whole name.
func SearchText(query string) string {
	best := ""
	for _, part := range strings.FieldsFunc(query, func(r rune) bool { return strings.ContainsRune(standIns, r) }) {
		if part = strings.TrimSpace(part); utf8.RuneCountInString(part) > utf8.RuneCountInString(best) {
			best = part
		}
	}
	if best == "" {
		return query
	}
	return best
}
