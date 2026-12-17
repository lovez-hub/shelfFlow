package release

import (
	"regexp"
	"unicode/utf8"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/strict"
)

type Command struct {
	Expected        int
	DraftID         string
	Restore         int
	Reason          string
	Acknowledgement *Acknowledgement
}

type Acknowledgement struct {
	ReviewID  string
	Confirmed bool
	Reason    string
}

var reviewID = regexp.MustCompile("^[0-9a-f]{64}$")

func parseAcknowledgement(value any) (*Acknowledgement, error) {
	obj, _ := value.(map[string]any)
	id, _ := obj["review_id"].(string)
	confirmed, _ := obj["confirmed"].(bool)
	reason, _ := obj["reason"].(string)
	reason = strict.TrimText(reason)
	if !strict.Exact(obj, "review_id", "confirmed", "reason") || !reviewID.MatchString(id) || !confirmed || reason == "" || utf8.RuneCountInString(reason) > 400 {
		return nil, fault.Invalid
	}
	return &Acknowledgement{ReviewID: id, Confirmed: confirmed, Reason: reason}, nil
}

func Parse(o map[string]any) (Command, error) {
	expected, ok := strict.Integer(o["expected_version"])
	c := Command{Expected: expected}
	if !ok || expected < 0 {
		return c, fault.Invalid
	}
	if strict.Only(o, "expected_version", "draft_id", "acknowledgement") {
		c.DraftID, ok = strict.UUID(o["draft_id"])
		if !ok {
			return c, fault.Invalid
		}
		if value, provided := o["acknowledgement"]; provided {
			var err error
			c.Acknowledgement, err = parseAcknowledgement(value)
			return c, err
		}
		return c, nil
	}
	if expected < 1 || !strict.Exact(o, "expected_version", "restore_version", "reason") {
		return c, fault.Invalid
	}
	c.Restore, ok = strict.Integer(o["restore_version"])
	reason, _ := o["reason"].(string)
	c.Reason = strict.TrimText(reason)
	if !ok || c.Restore < 1 || c.Reason == "" {
		return c, fault.Invalid
	}
	return c, nil
}
