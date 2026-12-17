package monitor

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func scrape(t *testing.T, m *Metrics) string {
	t.Helper()
	recorder := httptest.NewRecorder()
	m.Handler().ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/metrics", nil))
	if recorder.Code != http.StatusOK {
		t.Fatalf("scrape failed with %d", recorder.Code)
	}
	return recorder.Body.String()
}

func TestOperations(t *testing.T) {
	healthy := func(ctx context.Context) error { return ctx.Err() }
	down := func(context.Context) error { return errors.New("private upstream address") }
	m := New(healthy, down)
	const release = "PUT /api/v1/forms/{key}/releases/{id}"
	const upload = "PUT /api/v1/inspections/{id}/offline"
	for _, status := range []int{201, 200, 409, 422, 503} {
		m.Observe(release, status, 120*time.Millisecond)
	}
	m.Observe(upload, 201, 420*time.Millisecond)
	m.Observe(upload, 409, 170*time.Millisecond)
	var wg sync.WaitGroup
	for range 40 {
		wg.Go(func() { m.Observe(upload, 200, 1200*time.Microsecond) })
	}
	wg.Wait()
	data := scrape(t, m)
	for _, expected := range []string{
		"shelfflow_http_request_duration_seconds_bucket{",
		`shelfflow_http_request_duration_seconds_count{route="PUT /api/v1/forms/{key}/releases/{id}"} 5`,
		`shelfflow_http_requests_total{route="PUT /api/v1/inspections/{id}/offline",status="200"} 40`,
		`shelfflow_operations_total{operation="release",outcome="created"} 1`,
		`shelfflow_operations_total{operation="release",outcome="replay"} 1`,
		`shelfflow_operations_total{operation="release",outcome="conflict"} 1`,
		`shelfflow_operations_total{operation="release",outcome="rejected"} 1`,
		`shelfflow_operations_total{operation="release",outcome="error"} 1`,
		`shelfflow_operations_total{operation="offline",outcome="conflict"} 1`,
		`shelfflow_dependency_up{service="postgres"} 1`,
		`shelfflow_dependency_up{service="authoring"} 0`,
	} {
		if !strings.Contains(data, expected) {
			t.Errorf("missing series %s", expected)
		}
	}
	if strings.Contains(data, "private upstream") {
		t.Fatal("leaked probe error")
	}
	if strings.Contains(scrape(t, New(down, healthy)), "shelfflow_http_requests_total{") {
		t.Fatal("registries shared state")
	}
}

func TestProbeDeadline(t *testing.T) {
	check := func(ctx context.Context) error {
		end, ok := ctx.Deadline()
		if !ok || time.Until(end) > 2*time.Second {
			t.Error("probe has no short deadline")
		}
		return nil
	}
	_ = scrape(t, New(check, check))
}
