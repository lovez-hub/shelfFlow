package httpapi

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"shelfflow.local/core/internal/authoring"
	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/inspection"
	"shelfflow.local/core/internal/page"
	"shelfflow.local/core/internal/release"
	"shelfflow.local/core/internal/session"
	"shelfflow.local/core/internal/strict"
)

// Observer receives a registered route pattern after the API encodes its response.
type Observer func(pattern string, status int, elapsed time.Duration)

type api struct {
	observe     Observer
	db          *pgxpool.Pool
	drafts      *authoring.Client
	releases    release.Service
	inspections inspection.Service
	cursors     page.Signer
}

type request struct {
	*http.Request
	trace, token, key, id string
	user                  session.User
	query                 url.Values
	raw                   []byte
	body                  map[string]any
}

type endpoint func(request) (int, any, error)

// New constructs the public API without a metrics observer.
func New(db *pgxpool.Pool, drafts *authoring.Client, secret string) http.Handler {
	return NewObserved(db, drafts, secret, nil)
}

// NewObserved attaches an optional observer without exposing the private metrics endpoint.
func NewObserved(db *pgxpool.Pool, drafts *authoring.Client, secret string, observe Observer) http.Handler {
	a := api{
		observe:     observe,
		db:          db,
		drafts:      drafts,
		releases:    release.Service{DB: db, Drafts: drafts},
		inspections: inspection.Service{DB: db, Offline: inspection.NewOffline(secret)},
		cursors:     page.NewSigner(secret),
	}
	mux := http.NewServeMux()
	route := func(pattern, role string, handler endpoint) {
		mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) { a.serve(w, r, role, handler) })
	}
	route("GET /readyz", "public", a.ready)
	route("POST /api/v1/sessions", "public", a.login)
	route("DELETE /api/v1/sessions/current", "", a.logout)
	route("GET /api/v1/forms", "", a.forms)
	route("GET /api/v1/forms/{key}/drafts", "manager", a.draft)
	route("GET /api/v1/forms/{key}/drafts/{id}", "manager", a.draft)
	route("GET /api/v1/forms/{key}/drafts/{id}/review", "manager", a.review)
	route("PUT /api/v1/forms/{key}/drafts/{id}", "manager", a.draft)
	route("GET /api/v1/forms/{key}/releases", "manager", a.listReleases)
	route("GET /api/v1/forms/{key}/releases/{id}", "manager", a.getRelease)
	route("PUT /api/v1/forms/{key}/releases/{id}", "manager", a.publish)
	route("GET /api/v1/inspections", "", a.listInspections)
	route("GET /api/v1/offline/forms", "employee", a.catalog)
	route("PUT /api/v1/inspections/{id}/offline", "employee", a.receiveOffline)
	route("GET /api/v1/inspections/{id}", "", a.getInspection)
	route("PUT /api/v1/inspections/{id}", "employee", a.start)
	route("PUT /api/v1/inspections/{id}/result", "employee", a.submit)
	route("PUT /api/v1/inspections/{id}/acknowledgement", "manager", a.acknowledge)
	return mux
}

func (a api) serve(w http.ResponseWriter, r *http.Request, role string, handler endpoint) {
	started := time.Now()
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()
	var id [16]byte
	rand.Read(id[:])
	req := request{Request: r.WithContext(ctx), trace: hex.EncodeToString(id[:])}
	w.Header().Set("X-Request-ID", req.trace)
	w.Header().Set("Cache-Control", "no-store")
	status, data, err := a.dispatch(&req, role, handler)
	if err != nil {
		problem, ok := errors.AsType[*fault.Error](err)
		if !ok {
			problem = fault.Unavailable
			// Do not log SQL parameters, application data or transport URLs.
			if pg, ok := errors.AsType[*pgconn.PgError](err); ok {
				slog.Error("database request failed", "request_id", req.trace, "sqlstate", pg.Code)
			}
		}
		status = problem.Status
		data = struct {
			*fault.Error
			RequestID string `json:"request_id"`
		}{problem, req.trace}
	}
	if status != http.StatusNoContent {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
	}
	w.WriteHeader(status)
	if status != http.StatusNoContent {
		if err := json.NewEncoder(w).Encode(data); err != nil {
			slog.Warn("response interrupted", "request_id", req.trace)
		}
	}
	elapsed := time.Since(started)
	if a.observe != nil {
		a.observe(r.Pattern, status, elapsed)
	}
	if r.Pattern != "GET /readyz" || status >= 400 {
		slog.Info("request", "request_id", req.trace, "route", r.Pattern, "status", status, "duration_ms", elapsed.Milliseconds())
	}
}

func bearer(h http.Header) string {
	if len(h.Values("Authorization")) != 1 {
		return ""
	}
	parts := strings.Fields(h.Get("Authorization"))
	if len(parts) != 2 || !strings.EqualFold(parts[0], "Bearer") {
		return ""
	}
	return parts[1]
}

func (a api) dispatch(r *request, role string, handler endpoint) (int, any, error) {
	var err error
	if role != "public" {
		r.token = bearer(r.Header)
		r.user, err = session.Authenticate(r.Context(), a.db, r.token)
		if err != nil {
			return 0, nil, err
		}
		if role != "" && r.user.Role != role {
			return 0, nil, fault.Forbidden
		}
	}
	if r.key = r.PathValue("key"); r.key != "" && !strict.FormKey(r.key) {
		return 0, nil, fault.BadRequest
	}
	if pathID := r.PathValue("id"); pathID != "" {
		var ok bool
		if r.id, ok = strict.UUID(pathID); !ok {
			return 0, nil, fault.BadRequest
		}
	}
	r.query, err = url.ParseQuery(r.URL.RawQuery)
	if err != nil {
		return 0, nil, fault.BadRequest
	}
	if r.Method == http.MethodPut || r.Method == http.MethodPost {
		const limit = 64 << 10
		r.raw, err = io.ReadAll(io.LimitReader(r.Body, limit+1))
		if err != nil {
			return 0, nil, fault.BadRequest
		}
		if len(r.raw) > limit {
			return 0, nil, fault.TooLarge
		}
		value, err := strict.Decode(r.raw)
		if err != nil {
			return 0, nil, fault.BadRequest
		}
		var ok bool
		if r.body, ok = value.(map[string]any); !ok {
			return 0, nil, fault.Invalid
		}
	}
	return handler(*r)
}
