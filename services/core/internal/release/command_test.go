package release

import (
	"encoding/json"
	"strings"
	"testing"

	"shelfflow.local/core/internal/strict"
)

func TestParse(t *testing.T) {
	for _, body := range []string{
		`{"draft_id":"3681d62e-67a7-42d2-b688-eeafd0d05421"}`,
		`{"draft_id":"invalid","expected_version":2}`,
		`{"restore_version":1,"expected_version":2,"reason":"  "}`,
		`{"restore_version":1,"expected_version":2,"reason":"ok","draft_id":null}`,
		`{"restore_version":1,"expected_version":0,"reason":"ok"}`,
	} {
		v, err := strict.Decode([]byte(body))
		if err != nil {
			t.Fatal(err)
		}
		if _, err := Parse(v.(map[string]any)); err == nil {
			t.Errorf("accepted %s", body)
		}
	}
}

func TestAcknowledgement(t *testing.T) {
	t.Parallel()
	for _, tc := range []struct {
		name       string
		confirmed  any
		id, reason string
		ok         bool
	}{
		{"accepted", true, strings.Repeat("a", 64), "  Проверено  ", true},
		{"maximum", true, strings.Repeat("b", 64), strings.Repeat("Ф", 400), true},
		{"too long", true, strings.Repeat("c", 64), strings.Repeat("Ф", 401), false},
		{"blank", true, strings.Repeat("d", 64), " \t\u00a0\ufeff", false},
		{"no consent", false, strings.Repeat("e", 64), "Confirmed", false},
		{"wrong type", "true", strings.Repeat("e", 64), "Confirmed", false},
		{"bad id", true, strings.Repeat("z", 64), "Confirmed", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			ack := map[string]any{"review_id": tc.id, "confirmed": tc.confirmed, "reason": tc.reason}
			body := map[string]any{"draft_id": "3681d62e-67a7-42d2-b688-eeafd0d05421", "expected_version": json.Number("1"), "acknowledgement": ack}
			c, err := Parse(body)
			if (err == nil) != tc.ok {
				t.Fatalf("valid=%t, got %v", tc.ok, err)
			}
			if tc.ok && (c.Acknowledgement == nil || c.Acknowledgement.Reason != strict.TrimText(tc.reason) || c.Reason != "") {
				t.Errorf("wrong approval: %+v", c)
			}
			ack["extra"] = true
			if _, err = Parse(body); err == nil {
				t.Error("accepted extra property")
			}
		})
	}
}
