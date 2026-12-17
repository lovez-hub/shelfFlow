package release

import (
	"errors"
	"fmt"
	"slices"
	"testing"

	"shelfflow.local/core/internal/authoring"
	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/form"
)

func dairyDraft(showWhenDamaged bool) authoring.Draft {
	version := 1
	return authoring.Draft{
		ID: "3681d62e-67a7-42d2-b688-eeafd0d05421", FormKey: "dairy", BaseVersion: &version,
		Schema: []byte(fmt.Sprintf(`{"schema_version":1,"title":"Dairy","components":[
  {"type":"number_input","id":"quantity","label":"Qty","required":true,"min":1,"max":9999},
  {"type":"date_picker","id":"expires_on","label":"Until","required":true},
  {"type":"checkbox","id":"damaged","label":"Damaged","required":true},
  {"type":"text_input","id":"comment","label":"Comment","required":true,"max_length":240,
  "visible_if":{"field":"damaged","equals":%t}}]}`, showWhenDamaged)),
	}
}

func TestReviewOutcomes(t *testing.T) {
	t.Parallel()
	for _, tc := range []struct {
		name  string
		rule  bool
		want  []bool
		codes []string
	}{
		{"correct rule", true, []bool{true, true, true, true}, []string{"required", "", "required", ""}},
		{"inverted rule", false, []bool{true, false, false, false}, []string{"required", "required", "", "hidden"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			draft := dairyDraft(tc.rule)
			review, err := evaluate("store", draft, nil)
			if err != nil {
				t.Fatal(err)
			}
			if len(review.Cases) != 4 || review.DraftID != draft.ID || review.BaseVersion != 1 || len(review.ID) != 64 {
				t.Fatalf("invalid review: %+v", review)
			}
			for i, c := range review.Cases {
				if c.Matches != tc.want[i] {
					t.Fatalf("unexpected case %d: %+v", i, c)
				}
				wantErrors := []form.FieldError{}
				if tc.codes[i] != "" {
					path := "/answers/comment"
					if i == 0 {
						path = "/answers/damaged"
					}
					wantErrors = append(wantErrors, form.FieldError{Path: path, Code: tc.codes[i]})
				}
				if !slices.Equal(c.Errors, wantErrors) {
					t.Fatalf("case %d: errors %v, want %v", i, c.Errors, wantErrors)
				}
				if slices.Contains(c.Visible, "comment") != (i != 0 && (i >= 2) == tc.rule) {
					t.Fatalf("visibility %v", c.Visible)
				}
			}
			again, err := evaluate("store", draft, nil)
			if err != nil || again.ID != review.ID {
				t.Fatalf("not stable: %v", err)
			}
			if tc.rule {
				if err = review.approve(nil); err != nil {
					t.Fatal(err)
				}
				if err = review.approve(&Acknowledgement{ReviewID: review.ID, Confirmed: true, Reason: "No mismatch"}); !errors.Is(err, fault.Invalid) {
					t.Fatalf("spurious approval %v", err)
				}
			} else {
				if err = review.approve(nil); !errors.Is(err, fault.ReviewRequired) {
					t.Fatalf("bypass %v", err)
				}
				for _, change := range []string{"tenant", "draft", "rule", "version"} {
					other := dairyDraft(false)
					store := "store"
					switch change {
					case "tenant":
						store = "other"
					case "draft":
						other.ID = "df5f1078-38a3-4ee7-805b-9a70027c1c89"
					case "rule":
						other = dairyDraft(true)
					case "version":
						*other.BaseVersion = 2
					}
					prev, e := evaluate(store, other, nil)
					if e != nil {
						t.Fatal(e)
					}
					if err = review.approve(&Acknowledgement{ReviewID: prev.ID, Confirmed: true, Reason: "test"}); !errors.Is(err, fault.ReviewChanged) {
						t.Fatalf("accepted stale %s: %v", change, err)
					}
				}
				if err = review.approve(&Acknowledgement{ReviewID: review.ID, Confirmed: true, Reason: "Rule changed"}); err != nil || review.OverrideReason != "Rule changed" {
					t.Fatalf("missing approval %v", err)
				}
			}
		})
	}
}

func TestReviewCoverage(t *testing.T) {
	t.Parallel()
	draft := dairyDraft(true)
	before := draft.Schema
	draft.Schema = []byte(`{"schema_version":1,"title":"Base","components":[{"id":"quantity","label":"Qty","type":"number_input","min":1,"max":9999,"required":true}]}`)
	// No packaging rule in either version. Do not claim a match or block publication.
	review, err := evaluate("store", draft, nil)
	if err != nil || review.Cases == nil || len(review.Cases) != 0 || review.approve(nil) != nil {
		t.Fatalf("base form %v %v", review, err)
	}
	// Removing a covered question should warn, not disable the check silently.
	removed, err := evaluate("store", draft, before)
	if err != nil || len(removed.Cases) != 4 || !errors.Is(removed.approve(nil), fault.ReviewRequired) {
		t.Fatalf("removed question: %v %v", removed, err)
	}
	draft.Schema = []byte(`{"schema_version":2}`)
	if _, err = evaluate("store", draft, before); err == nil {
		t.Fatal("invalid schema passed review")
	}
}
