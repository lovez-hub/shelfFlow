// Package monitor owns the private Prometheus registry for a single API instance.
package monitor

import (
	"context"
	"net/http"
	"strconv"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

// Metrics keeps counters and dependency checks scoped to one API instance.
type Metrics struct {
	registry   *prometheus.Registry
	requests   *prometheus.CounterVec
	duration   *prometheus.HistogramVec
	operations *prometheus.CounterVec
}

// Probe checks a dependency within the scrape deadline.
type Probe func(context.Context) error

// New creates a private registry with zero-valued series for all operation outcomes.
func New(postgres, authoring Probe) *Metrics {
	m := &Metrics{
		registry: prometheus.NewRegistry(),
		requests: prometheus.NewCounterVec(prometheus.CounterOpts{
			Name: "shelfflow_http_requests_total",
			Help: "Completed API requests by registered route and status code.",
		}, []string{"route", "status"}),
		duration: prometheus.NewHistogramVec(prometheus.HistogramOpts{
			Name:    "shelfflow_http_request_duration_seconds",
			Help:    "API duration including authentication and response encoding.",
			Buckets: []float64{.00025, .0005, .001, .0025, .005, .01, .025, .05, .1, .2, .3, .5, 1, 2, 3, 5, 6},
		}, []string{"route"}),
		operations: prometheus.NewCounterVec(prometheus.CounterOpts{
			Name: "shelfflow_operations_total",
			Help: "Release and offline upload attempts, separating first writes from replays.",
		}, []string{"operation", "outcome"}),
	}
	m.registry.MustRegister(m.requests, m.duration, m.operations,
		readiness("postgres", postgres), readiness("authoring", authoring))
	for _, op := range []string{"release", "offline"} {
		for _, result := range []string{"created", "replay", "conflict", "rejected", "error"} {
			m.operations.WithLabelValues(op, result)
		}
	}
	return m
}

func readiness(service string, probe Probe) prometheus.GaugeFunc {
	return prometheus.NewGaugeFunc(prometheus.GaugeOpts{
		Name:        "shelfflow_dependency_up",
		Help:        "Dependency readiness at scrape time. Authoring includes MongoDB.",
		ConstLabels: prometheus.Labels{"service": service},
	}, func() float64 {
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		if probe(ctx) != nil {
			return 0
		}
		return 1
	})
}

// Observe accepts only patterns registered on the API mux, never URI values.
func (m *Metrics) Observe(pattern string, status int, elapsed time.Duration) {
	m.requests.WithLabelValues(pattern, strconv.Itoa(status)).Inc()
	m.duration.WithLabelValues(pattern).Observe(elapsed.Seconds())
	switch pattern {
	case "PUT /api/v1/forms/{key}/releases/{id}":
		m.operations.WithLabelValues("release", outcome(status)).Inc()
	case "PUT /api/v1/inspections/{id}/offline":
		m.operations.WithLabelValues("offline", outcome(status)).Inc()
	}
}

func outcome(status int) string {
	switch {
	case status == http.StatusCreated:
		return "created"
	case status == http.StatusOK:
		return "replay"
	case status == http.StatusConflict:
		return "conflict"
	case status >= 400 && status < 500:
		return "rejected"
	default:
		return "error"
	}
}

// Handler exposes bounded scrapes on the internal listener.
func (m *Metrics) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.Handle("GET /metrics", promhttp.HandlerFor(m.registry, promhttp.HandlerOpts{
		MaxRequestsInFlight: 2, Timeout: 3 * time.Second,
	}))
	return mux
}
