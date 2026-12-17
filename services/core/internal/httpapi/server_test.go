package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestBoundary(t *testing.T) {
	server := New(nil, nil, t.Name())
	cases := []struct {
		name, method, path, body string
		status                   int
	}{
		{"no session", "GET", "/forms", "", 401},
		{"offline forms need a session", "GET", "/offline/forms", "", 401},
		{"offline receipt needs a session", "PUT", "/inspections/3681d62e-67a7-42d2-b688-eeafd0d05421/offline", "{}", 401},
		{"reader needs a session", "PUT", "/inspections/3681d62e-67a7-42d2-b688-eeafd0d05421/acknowledgement", "{}", 401},
		{"review needs a session", "GET", "/forms/dairy/drafts/3681d62e-67a7-42d2-b688-eeafd0d05421/review", "", 401},
		{"invalid syntax", "POST", "/sessions", "[", 400},
		{"duplicate names", "POST", "/sessions", `{"login":"a","login":"b"}`, 400},
		{"not an object", "POST", "/sessions", "[]", 422},
		{"empty login", "POST", "/sessions", `{"login":"","password":"a"}`, 422},
		{"forged role", "POST", "/sessions", `{"login":"a","password":"b","role":"manager"}`, 422},
		{"body limit", "POST", "/sessions", strings.Repeat("x", 65537), 413},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			req := httptest.NewRequest(c.method, "/api/v1"+c.path, strings.NewReader(c.body))
			req.Header.Set("X-Request-ID", "external")
			res := httptest.NewRecorder()
			server.ServeHTTP(res, req)
			if res.Code != c.status {
				t.Fatalf("got %d, want %d", res.Code, c.status)
			}
			var errBody struct {
				RequestID     string `json:"request_id"`
				Code, Message string
			}
			if err := json.Unmarshal(res.Body.Bytes(), &errBody); err != nil {
				t.Fatal(err)
			}
			if errBody.RequestID == "" || errBody.RequestID == "external" || errBody.RequestID != res.Header().Get("X-Request-ID") ||
				errBody.Code == "" || errBody.Message == "" {
				t.Error("missing error metadata")
			}
		})
	}
}

func TestAuthorization(t *testing.T) {
	for _, s := range []string{"", "x", "Bearer", "Token abc", "Bearer a b"} {
		header := http.Header{"Authorization": {s}}
		if bearer(header) != "" {
			t.Errorf("accepted %q", s)
		}
	}
}
