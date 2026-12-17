package inspection

import (
	"encoding/json"
	"strings"
	"testing"

	"shelfflow.local/core/internal/session"
)

func TestOfflineInput(t *testing.T) {
	t.Parallel()
	data := map[string]any{"form_key": "dairy", "delivery_ref": "SF-204", "line_no": json.Number("8"),
		"client_schema_version": json.Number("1"), "version": json.Number("2"), "grant": strings.Repeat("a", 64), "answers": map[string]any{"quantity": json.Number("8")}}
	c, err := ParseOffline(data)
	if err != nil || c.Version != 2 || c.Line != 8 || c.FormKey != "dairy" || c.Grant != data["grant"] {
		t.Fatalf("valid offline submission: %v", err)
	}
	data["version"] = json.Number("9223372036854775808")
	if _, err := ParseOffline(data); err == nil {
		t.Error("accepted a version outside the integer range")
	}
	data["version"] = json.Number("2")
	for key, bad := range map[string]any{"version": json.Number("0"), "grant": strings.Repeat("g", 64), "answers": nil, "employee_id": "actor", "line_no": json.Number("0")} {
		original, known := data[key]
		data[key] = bad
		if _, err := ParseOffline(data); err == nil {
			t.Errorf("accepted invalid %s", key)
		}
		if known {
			data[key] = original
		} else {
			delete(data, key)
		}
	}
}

func TestOfflineGrantScope(t *testing.T) {
	t.Parallel()
	s := NewOffline("first")
	u := session.User{ID: "employee", StoreID: "west", Role: "employee"}
	grant := s.grant(u, "dairy", 2, "r1")
	if grant != s.grant(u, "dairy", 2, "r1") || len(grant) != 64 {
		t.Fatal("unstable grant")
	}
	for _, other := range []string{
		NewOffline("second").grant(u, "dairy", 2, "r1"),
		s.grant(session.User{ID: "other", StoreID: u.StoreID}, "dairy", 2, "r1"),
		s.grant(session.User{ID: u.ID, StoreID: "east"}, "dairy", 2, "r1"),
		s.grant(u, "produce", 2, "r1"), s.grant(u, "dairy", 3, "r1"), s.grant(u, "dairy", 2, "r2"),
	} {
		if grant == other {
			t.Fatal("reused grant outside its release scope")
		}
	}
}
