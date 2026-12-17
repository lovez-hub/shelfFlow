package inspection

import (
	"regexp"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/strict"
)

var delivery = regexp.MustCompile("^[A-Z0-9-]{1,32}$")

type Command struct {
	FormKey     string
	DeliveryRef string
	Line        int
}

func Parse(o map[string]any) (Command, error) {
	var c Command
	if !strict.Exact(o, "form_key", "delivery_ref", "line_no", "client_schema_version") {
		return c, fault.Invalid
	}
	return parseLine(o)
}

func parseLine(o map[string]any) (Command, error) {
	var c Command
	c.FormKey, _ = o["form_key"].(string)
	c.DeliveryRef, _ = o["delivery_ref"].(string)
	line, ok := strict.Integer(o["line_no"])
	if !strict.FormKey(c.FormKey) || !delivery.MatchString(c.DeliveryRef) || !ok || line < 1 || line > 9999 {
		return c, fault.Invalid
	}
	c.Line = line
	if n, ok := strict.Integer(o["client_schema_version"]); !ok || n != 1 {
		return c, fault.Validation("unsupported_schema", "Обновите приложение для работы с этой формой.", nil)
	}
	return c, nil
}
