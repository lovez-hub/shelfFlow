package form

import (
	"encoding/json"
	"os"
	"shelfflow.local/core/internal/strict"
	"slices"
	"testing"
)

func cases[T any](t *testing.T, name string) []T {
	t.Helper()
	data, err := os.ReadFile("../../../../contracts/cases/" + name + ".json")
	if err != nil {
		t.Fatal(err)
	}
	var entries []T
	if err = json.Unmarshal(data, &entries); err != nil {
		t.Fatal(err)
	}
	if len(entries) == 0 {
		t.Fatal("empty fixtures")
	}
	return entries
}

func TestParse(t *testing.T) {
	type testCase struct {
		Name   string
		Schema json.RawMessage
		Valid  bool
	}
	for _, c := range cases[testCase](t, "schemas") {
		t.Run(c.Name, func(t *testing.T) {
			_, issues := Parse(c.Schema)
			if (len(issues) == 0) != c.Valid {
				t.Fatalf("expected valid=%t, got %v", c.Valid, issues)
			}
		})
	}
}

func TestValidateAnswers(t *testing.T) {
	type testCase struct {
		Name            string
		Schema, Answers json.RawMessage
		Visible         []string
		Errors          []FieldError
	}
	for _, c := range cases[testCase](t, "answers") {
		t.Run(c.Name, func(t *testing.T) {
			schema, issues := Parse(c.Schema)
			if len(issues) != 0 {
				t.Fatal(issues)
			}
			answers, err := strict.Decode(c.Answers)
			if err != nil {
				t.Fatal(err)
			}
			object := answers.(map[string]any)
			visible := schema.Visible(object)
			if !slices.Equal(visible, c.Visible) {
				t.Fatalf("visible %v, want %v", visible, c.Visible)
			}
			_, issues = schema.ValidateAnswers(object)
			if !slices.Equal(issues, c.Errors) {
				t.Fatalf("issues %v, want %v", issues, c.Errors)
			}
		})
	}
}
