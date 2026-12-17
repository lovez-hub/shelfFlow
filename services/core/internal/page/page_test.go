package page

import (
	"net/url"
	"testing"
)

func TestCursorScope(t *testing.T) {
	signer := NewSigner(t.Name())
	params := url.Values{"limit": {"1"}, "form_key": {"dairy"}}
	first, err := signer.Parse(params, "owner", "form_key")
	if err != nil || first.Limit != 1 {
		t.Fatal(err)
	}
	response := Finish(first, []int{3, 2}, func(v int) Key { return Key{Version: v} })
	if len(response.Items) != 1 || response.NextCursor == nil {
		t.Fatalf("page %v", response)
	}
	params.Set("cursor", *response.NextCursor)
	next, err := signer.Parse(params, "owner", "form_key")
	if err != nil || next.After.Version != 3 {
		t.Fatal("cursor failed to round-trip")
	}
	if _, err := NewSigner(t.Name()+"-rotated").Parse(params, "owner", "form_key"); err == nil {
		t.Error("cursor survived a change of signing key")
	}
	if _, err := signer.Parse(params, "colleague", "form_key"); err == nil {
		t.Error("cursor crossed users")
	}
	params.Set("form_key", "produce")
	if _, err := signer.Parse(params, "owner", "form_key"); err == nil {
		t.Error("cursor crossed filters")
	}
}
