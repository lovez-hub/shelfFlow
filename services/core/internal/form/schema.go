// Package form implements the supported schema language and its answer rules.
package form

import (
	"fmt"
	"regexp"
	"unicode/utf8"

	"shelfflow.local/core/internal/strict"
)

type FieldError struct {
	Path string `json:"path"`
	Code string `json:"code"`
}

type Schema struct{ fields []field }

// HasField checks a stable identifier, independent of the display label.
func (s Schema) HasField(id, kind string) bool {
	for _, f := range s.fields {
		if f.id == id {
			return f.kind == kind
		}
	}
	return false
}

type field struct {
	id, kind  string
	required  bool
	min, max  int
	dependsOn string
	equals    bool
}

var identifier = regexp.MustCompile("^[a-z][a-z0-9_]{0,39}$")

// Parse checks a snapshot again before publishing it, even if authoring accepted it.
func Parse(data []byte) (Schema, []FieldError) {
	invalid := func(path string) (Schema, []FieldError) {
		return Schema{}, []FieldError{{Path: "/schema" + path, Code: "invalid_schema"}}
	}
	value, err := strict.Decode(data)
	o, ok := value.(map[string]any)
	if err != nil || !ok || !strict.Exact(o, "schema_version", "title", "components") {
		return invalid("")
	}
	if n, ok := strict.Integer(o["schema_version"]); !ok || n != 1 {
		return invalid("/schema_version")
	}
	if !validLabel(o["title"]) {
		return invalid("/title")
	}
	items, ok := o["components"].([]any)
	if !ok || len(items) < 1 || len(items) > 30 {
		return invalid("/components")
	}
	seen := make(map[string]field, len(items))
	var schema Schema
	for i, item := range items {
		component, _ := item.(map[string]any)
		f, ok := parseField(component, seen)
		if !ok {
			return invalid(fmt.Sprintf("/components/%d", i))
		}
		seen[f.id] = f
		schema.fields = append(schema.fields, f)
	}
	return schema, nil
}

func validLabel(v any) bool {
	s, ok := v.(string)
	n := utf8.RuneCountInString(strict.TrimText(s))
	return ok && n > 0 && n <= 100
}

func parseField(o map[string]any, seen map[string]field) (field, bool) {
	id, _ := o["id"].(string)
	kind, _ := o["type"].(string)
	required, ok := o["required"].(bool)
	_, duplicate := seen[id]
	if !ok || !identifier.MatchString(id) || duplicate || !validLabel(o["label"]) {
		return field{}, false
	}
	f := field{id: id, kind: kind, required: required}
	allowed := []string{"id", "type", "label", "required", "visible_if"}
	switch kind {
	case "number_input":
		min, minOK := strict.Integer(o["min"])
		max, maxOK := strict.Integer(o["max"])
		if !minOK || !maxOK || min < -1000000 || max > 1000000 || min > max {
			return field{}, false
		}
		f.min, f.max = min, max
		allowed = append(allowed, "min", "max")
	case "text_input":
		max, ok := strict.Integer(o["max_length"])
		if !ok || max < 1 || max > 500 {
			return field{}, false
		}
		f.max = max
		allowed = append(allowed, "max_length")
	case "checkbox", "date_picker":
	default:
		return field{}, false
	}
	if !strict.Only(o, allowed...) {
		return field{}, false
	}
	if v, exists := o["visible_if"]; exists {
		condition, _ := v.(map[string]any)
		key, _ := condition["field"].(string)
		equals, ok := condition["equals"].(bool)
		source := seen[key]
		if !strict.Exact(condition, "field", "equals") || !ok || source.kind != "checkbox" || !source.required || source.dependsOn != "" {
			return field{}, false
		}
		f.dependsOn, f.equals = key, equals
	}
	return f, true
}
