package authoring

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"shelfflow.local/core/internal/session"
)

func TestDraftRouting(t *testing.T) {
	u := session.User{ID: "actor", StoreID: "shop", Role: "manager"}
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test" || r.Header.Get("X-Actor-ID") != "actor" || r.Header.Get("X-Request-ID") != "id" {
			t.Error("incorrect service headers")
		}
		if r.URL.RequestURI() != "/internal/v1/stores/shop/forms/dairy/drafts?limit=1" {
			t.Error("incorrect scope")
		}
		_, err := io.WriteString(w, `{"items":[],"next_cursor":null}`)
		if err != nil {
			t.Error(err)
		}
	}))
	defer target.Close()
	client := New(target.URL, "test")
	status, data, err := client.Do(t.Context(), u, "id", "GET", "dairy", "", "limit=1", nil)
	if err != nil || status != 200 || !strings.Contains(string(data), "items") {
		t.Errorf("result %d %v", status, err)
	}
}
