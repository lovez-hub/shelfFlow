package strict

import (
	"strings"
	"unicode"
)

// TrimText matches the form clients' Unicode White_Space plus the byte order mark.
func TrimText(s string) string {
	return strings.TrimFunc(s, func(r rune) bool { return unicode.IsSpace(r) || r == '\uFEFF' })
}
