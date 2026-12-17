package httpapi

import (
	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/inspection"
	"shelfflow.local/core/internal/release"
	"shelfflow.local/core/internal/session"
	"shelfflow.local/core/internal/strict"
)

func (a api) ready(r request) (int, any, error) {
	return 200, map[string]string{"status": "ok"}, a.db.Ping(r.Context())
}

func (a api) login(r request) (int, any, error) {
	login, _ := r.body["login"].(string)
	password, _ := r.body["password"].(string)
	if !strict.Exact(r.body, "login", "password") || login == "" || password == "" {
		return 0, nil, fault.Invalid
	}
	s, err := session.Login(r.Context(), a.db, login, password)
	return 201, s, err
}

func (a api) logout(r request) (int, any, error) {
	return 204, nil, session.Revoke(r.Context(), a.db, r.token)
}

func (a api) forms(r request) (int, any, error) {
	items, err := a.releases.Forms(r.Context(), r.user)
	return 200, map[string]any{"items": items}, err
}

func (a api) draft(r request) (int, any, error) {
	return a.drafts.Do(r.Context(), r.user, r.trace, r.Method, r.key, r.id, r.query.Encode(), r.raw)
}

func (a api) review(r request) (int, any, error) {
	if len(r.query) != 0 {
		return 0, nil, fault.BadRequest
	}
	result, err := a.releases.Review(r.Context(), r.user, r.trace, r.key, r.id)
	return 200, result, err
}

func (a api) listReleases(r request) (int, any, error) {
	w, err := a.cursors.Parse(r.query, r.token+r.URL.Path)
	if err != nil {
		return 0, nil, err
	}
	data, err := a.releases.List(r.Context(), r.user, r.key, w)
	return 200, data, err
}

func (a api) getRelease(r request) (int, any, error) {
	data, err := a.releases.Get(r.Context(), r.user, r.key, r.id)
	return 200, data, err
}

func written[T any](resource T, created bool, err error) (int, any, error) {
	if created {
		return 201, resource, err
	}
	return 200, resource, err
}

func (a api) publish(r request) (int, any, error) {
	c, err := release.Parse(r.body)
	if err != nil {
		return 0, nil, err
	}
	fingerprint, err := r.user.Fingerprint("/forms/"+r.key+"/releases/"+r.id, r.body)
	if err != nil {
		return 0, nil, err
	}
	return written(a.releases.Create(r.Context(), r.user, r.trace, r.key, r.id, c, fingerprint))
}

func (a api) listInspections(r request) (int, any, error) {
	w, err := a.cursors.Parse(r.query, r.token+r.URL.Path, "form_key", "status", "delivery_ref", "package_state")
	if err != nil {
		return 0, nil, err
	}
	data, err := a.inspections.List(r.Context(), r.user, r.query, w)
	return 200, data, err
}

func (a api) getInspection(r request) (int, any, error) {
	data, err := a.inspections.Get(r.Context(), r.user, r.id)
	return 200, data, err
}

func (a api) catalog(r request) (int, any, error) {
	if len(r.query) != 0 {
		return 0, nil, fault.BadRequest
	}
	items, err := a.inspections.Catalog(r.Context(), r.user)
	return 200, map[string]any{"items": items}, err
}

func (a api) receiveOffline(r request) (int, any, error) {
	if len(r.query) != 0 {
		return 0, nil, fault.BadRequest
	}
	c, err := inspection.ParseOffline(r.body)
	if err != nil {
		return 0, nil, err
	}
	fp, err := r.user.Fingerprint("/inspections/"+r.id+"/offline", r.body)
	if err != nil {
		return 0, nil, err
	}
	return written(a.inspections.ReceiveOffline(r.Context(), r.user, r.id, c, fp))
}

func (a api) start(r request) (int, any, error) {
	c, err := inspection.Parse(r.body)
	if err != nil {
		return 0, nil, err
	}
	fingerprint, err := r.user.Fingerprint("/inspections/"+r.id, r.body)
	if err != nil {
		return 0, nil, err
	}
	return written(a.inspections.Start(r.Context(), r.user, r.id, c, fingerprint))
}

func (a api) acknowledge(r request) (int, any, error) {
	if len(r.query) != 0 {
		return 0, nil, fault.BadRequest
	}
	if len(r.body) != 0 {
		return 0, nil, fault.Invalid
	}
	return written(a.inspections.Acknowledge(r.Context(), r.user, r.id))
}

func (a api) submit(r request) (int, any, error) {
	answers, ok := r.body["answers"].(map[string]any)
	if !ok || !strict.Exact(r.body, "answers") {
		return 0, nil, fault.Validation("invalid_answers", "Передайте только ответы на вопросы формы.", nil)
	}
	fingerprint, err := r.user.Fingerprint("/inspections/"+r.id+"/result", r.body)
	if err != nil {
		return 0, nil, err
	}
	return written(a.inspections.Submit(r.Context(), r.user, r.id, answers, fingerprint))
}
