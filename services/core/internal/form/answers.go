package form

import (
	"maps"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"shelfflow.local/core/internal/strict"
)

func (f field) visible(answers map[string]any) bool {
	if f.dependsOn == "" {
		return true
	}
	value, ok := answers[f.dependsOn].(bool)
	return ok && value == f.equals
}

func (s Schema) Visible(answers map[string]any) []string {
	var ids []string
	for _, f := range s.fields {
		if f.visible(answers) {
			ids = append(ids, f.id)
		}
	}
	return ids
}

func (s Schema) ValidateAnswers(answers map[string]any) (map[string]any, []FieldError) {
	clean := make(map[string]any)
	var issues []FieldError
	unknown := maps.Clone(answers)
	for _, f := range s.fields {
		delete(unknown, f.id)
		value, provided := answers[f.id]
		code := ""
		switch {
		case !f.visible(answers):
			if provided {
				code = "hidden"
			}
		case !provided:
			if f.required {
				code = "required"
			}
		default:
			value, code = f.validate(value)
			if code == "" && value != nil {
				clean[f.id] = value
			}
		}
		if code != "" {
			issues = append(issues, FieldError{Path: "/answers/" + f.id, Code: code})
		}
	}
	escape := strings.NewReplacer("~", "~0", "/", "~1")
	for _, key := range slices.Sorted(maps.Keys(unknown)) {
		issues = append(issues, FieldError{Path: "/answers/" + escape.Replace(key), Code: "unknown"})
	}
	return clean, issues
}

func (f field) validate(value any) (any, string) {
	switch f.kind {
	case "number_input":
		n, ok := strict.Integer(value)
		if !ok {
			return nil, "invalid_type"
		}
		if n < f.min || n > f.max {
			return nil, "out_of_range"
		}
		return n, ""
	case "checkbox":
		if b, ok := value.(bool); ok {
			return b, ""
		}
	case "date_picker":
		s, ok := value.(string)
		if !ok {
			return nil, "invalid_type"
		}
		if date, err := time.Parse(time.DateOnly, s); err != nil || date.Year() < 1 {
			return nil, "invalid_date"
		}
		return s, ""
	case "text_input":
		s, ok := value.(string)
		if !ok {
			return nil, "invalid_type"
		}
		s = strict.TrimText(s)
		if s == "" {
			if f.required {
				return nil, "required"
			}
			return nil, ""
		}
		if utf8.RuneCountInString(s) > f.max {
			return nil, "too_long"
		}
		return s, ""
	}
	return nil, "invalid_type"
}
