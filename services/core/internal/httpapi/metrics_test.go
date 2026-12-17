package httpapi

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"shelfflow.local/core/internal/monitor"
)

func TestPrivateMetrics(t *testing.T) {
	probe := func(context.Context) error { return nil }
	recorder := monitor.New(probe, probe)
	server := NewObserved(nil, nil, t.Name(), recorder.Observe)
	const private = "71993f37-06b6-46e6-ab12-7b6e4273d4d5"
	for _, path := range []string{"/api/v1/forms/dairy/releases/" + private + "?reason=private-text", "/api/v1/inspections/" + private + "/offline", "/unknown/" + private} {
		response := httptest.NewRecorder()
		server.ServeHTTP(response, httptest.NewRequest("PUT", path, strings.NewReader("{\"comment\":\"secret-input\"}")))
	}
	public := httptest.NewRecorder()
	server.ServeHTTP(public, httptest.NewRequest(http.MethodGet, "/metrics", nil))
	if public.Code != 404 {
		t.Fatal("exposed public metrics")
	}
	res := httptest.NewRecorder()
	recorder.Handler().ServeHTTP(res, httptest.NewRequest(http.MethodGet, "/metrics", nil))
	data := res.Body.String()
	for _, s := range []string{private, "dairy", "unknown", "private-text", "secret-input", "request_id"} {
		if strings.Contains(data, s) {
			t.Errorf("unexpected label %q", s)
		}
	}
	if !strings.Contains(data, `shelfflow_http_requests_total{route="PUT /api/v1/forms/{key}/releases/{id}",status="401"} 1`) {
		t.Error("missing template or status")
	}
}
