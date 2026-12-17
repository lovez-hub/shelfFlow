package authoring

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestReady(t *testing.T) {
	for _, code := range []int{200, 302, 503} {
		upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method != "GET" || r.URL.Path != "/readyz" || r.Header.Get("Authorization") != "" || r.Header.Get("X-Service-Token") != "" {
				t.Error("unexpected health probe")
			}
			w.Header().Set("Location", "/other")
			w.WriteHeader(code)
			_, _ = w.Write([]byte(`{"status":"ok"}`))
		}))
		err := New(upstream.URL, t.Name()).Ready(t.Context())
		upstream.Close()
		if (err == nil) != (code == 200) {
			t.Fatalf("status %d: %v", code, err)
		}
	}
}
