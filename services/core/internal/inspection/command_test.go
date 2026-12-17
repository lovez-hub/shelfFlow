package inspection

import (
	"encoding/json"
	"testing"
)

func TestStartInput(t *testing.T) {
	valid := func() map[string]any {
		return map[string]any{"form_key": "dairy", "delivery_ref": "SF-204", "line_no": json.Number("8"), "client_schema_version": json.Number("1")}
	}
	if _, err := Parse(valid()); err != nil {
		t.Fatal(err)
	}
	for key, value := range map[string]any{"line_no": json.Number("10000"), "delivery_ref": "sf", "form_key": "unknown", "client_schema_version": json.Number("2"), "employee_id": "actor"} {
		o := valid()
		o[key] = value
		if _, err := Parse(o); err == nil {
			t.Errorf("accepted bad %s", key)
		}
	}
}
