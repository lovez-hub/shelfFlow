package inspection

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/form"
	"shelfflow.local/core/internal/postgres"
	"shelfflow.local/core/internal/session"
)

type Service struct {
	DB      *pgxpool.Pool
	Offline OfflineSigner
}

type Summary struct {
	ID              string           `json:"inspection_id"`
	FormKey         string           `json:"form_key"`
	DeliveryRef     string           `json:"delivery_ref"`
	Line            int              `json:"line_no"`
	Version         int              `json:"version"`
	EmployeeID      string           `json:"employee_id"`
	Status          string           `json:"status"`
	StartedAt       time.Time        `json:"started_at"`
	PackageState    string           `json:"package_state,omitempty"`
	AnswerCount     *int             `json:"answer_count,omitempty"`
	Acknowledgement *Acknowledgement `json:"acknowledgement,omitempty"`
}

type Inspection struct {
	Summary
	Schema json.RawMessage `json:"schema"`
	Result *Result         `json:"result,omitempty"`
}

type Result struct {
	ID          string          `json:"inspection_id"`
	Version     int             `json:"version"`
	Answers     json.RawMessage `json:"answers"`
	CompletedAt time.Time       `json:"completed_at"`
}

const summary = `i.inspection_id,i.form_key,i.delivery_ref,i.line_no,r.version,i.employee_id,i.status,i.started_at`

const (
	baseJoins   = ` FROM inspections i JOIN releases r USING (release_id)`
	resultJoin  = ` LEFT JOIN results a USING (inspection_id)`
	receiptJoin = ` LEFT JOIN inspection_acknowledgements k ON k.inspection_id=i.inspection_id AND k.store_id=i.store_id`
	// The pinned component ID and type give "damaged" its meaning. A missing
	// question or missing answer must never be treated as an explicit false.
	packageState = `CASE
    WHEN NOT ((r.snapshot->'components') @> '[{"id":"damaged","type":"checkbox"}]'::jsonb) THEN 'not_asked'
    WHEN a.answers @> '{"damaged":true}'::jsonb THEN 'damaged'
    WHEN a.answers @> '{"damaged":false}'::jsonb THEN 'intact'
    ELSE 'unanswered' END`
	managerFields = `,` + packageState + `,
    (SELECT count(*) FROM jsonb_object_keys(a.answers)),
    CASE WHEN k.inspection_id IS NOT NULL THEN jsonb_build_object(
        'acknowledged_by',k.acknowledged_by,'acknowledged_at',k.acknowledged_at) END`
)

func (i *Summary) destinations(manager bool) []any {
	dest := []any{&i.ID, &i.FormKey, &i.DeliveryRef, &i.Line, &i.Version, &i.EmployeeID, &i.Status, &i.StartedAt}
	if manager {
		dest = append(dest, &i.PackageState, &i.AnswerCount, &i.Acknowledgement)
	}
	return dest
}

func read(ctx context.Context, db postgres.Queryer, user session.User, id string) (Inspection, []byte, error) {
	var item Inspection
	var fingerprint []byte
	var answers json.RawMessage
	var completed *time.Time
	manager := user.Role == "manager"
	fields, joins := summary, baseJoins+resultJoin
	if manager {
		fields += managerFields
		joins += receiptJoin
	}
	dest := append(item.destinations(manager), &item.Schema, &fingerprint, &answers, &completed)
	err := db.QueryRow(ctx, `SELECT `+fields+`,r.snapshot,i.fingerprint,a.answers,a.completed_at`+joins+`
 WHERE i.inspection_id=$1 AND i.store_id=$2 AND ($3 OR i.employee_id=$4)`,
		id, user.StoreID, manager, user.ID).Scan(dest...)
	if err != nil {
		return Inspection{}, nil, err
	}
	if completed != nil {
		item.Result = &Result{ID: id, Version: item.Version, Answers: answers, CompletedAt: *completed}
	}
	return item, fingerprint, nil
}

func (s Service) Get(ctx context.Context, user session.User, id string) (Inspection, error) {
	item, _, err := read(ctx, s.DB, user, id)
	if errors.Is(err, pgx.ErrNoRows) {
		return item, fault.NotFound
	}
	return item, err
}

func (s Service) Start(ctx context.Context, user session.User, id string, c Command, fingerprint []byte) (Inspection, bool, error) {
	// A retry belongs to the original inspection, even if the currently
	// selected category has no compatible release.
	if item, stored, err := read(ctx, s.DB, user, id); err == nil {
		if !bytes.Equal(stored, fingerprint) {
			return Inspection{}, false, fault.IDConflict
		}
		return item, false, nil
	} else if !errors.Is(err, pgx.ErrNoRows) {
		return Inspection{}, false, err
	}
	var result Inspection
	created := false
	err := pgx.BeginFunc(ctx, s.DB, func(tx pgx.Tx) error {
		// Lock the form first. A separate statement reads the release from a
		// fresh snapshot after any competing publication has committed.
		var version int
		err := tx.QueryRow(ctx, `SELECT COALESCE(current_version,0) FROM forms
   WHERE store_id=$1 AND form_key=$2 FOR SHARE`, user.StoreID, c.FormKey).Scan(&version)
		if errors.Is(err, pgx.ErrNoRows) {
			return fault.NotFound
		}
		if err != nil {
			return err
		}
		if version == 0 {
			return fault.NotFound
		}
		var releaseID string
		var snapshot json.RawMessage
		err = tx.QueryRow(ctx, `SELECT release_id,snapshot FROM releases
   WHERE store_id=$1 AND form_key=$2 AND version=$3`, user.StoreID, c.FormKey, version).Scan(&releaseID, &snapshot)
		if err != nil {
			return err
		}
		if _, fields := form.Parse(snapshot); len(fields) > 0 {
			return fault.Validation("unsupported_schema", "Обновите приложение для работы с этой формой.", fields)
		}
		tag, err := tx.Exec(ctx, `INSERT INTO inspections
   (inspection_id,store_id,form_key,delivery_ref,line_no,employee_id,release_id,fingerprint)
   VALUES ($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT DO NOTHING`,
			id, user.StoreID, c.FormKey, c.DeliveryRef, c.Line, user.ID, releaseID, fingerprint)
		if err != nil {
			return err
		}
		created = tag.RowsAffected() == 1
		item, stored, err := read(ctx, tx, user, id)
		if errors.Is(err, pgx.ErrNoRows) {
			return collision(ctx, tx, id)
		}
		if err != nil {
			return err
		}
		if !bytes.Equal(stored, fingerprint) {
			return fault.IDConflict
		}
		result = item
		return nil
	})
	return result, created, err
}

func (s Service) Submit(ctx context.Context, user session.User, id string, answers map[string]any, fingerprint []byte) (Result, bool, error) {
	result := Result{ID: id}
	created := false
	err := pgx.BeginFunc(ctx, s.DB, func(tx pgx.Tx) error {
		var status string
		var snapshot json.RawMessage
		err := tx.QueryRow(ctx, `SELECT i.status,r.version,r.snapshot FROM inspections i JOIN releases r USING(release_id)
   WHERE i.inspection_id=$1 AND i.store_id=$2 AND i.employee_id=$3 FOR UPDATE OF i`,
			id, user.StoreID, user.ID).Scan(&status, &result.Version, &snapshot)
		if errors.Is(err, pgx.ErrNoRows) {
			return fault.NotFound
		}
		if err != nil {
			return err
		}
		if status == "completed" {
			var stored []byte
			err = tx.QueryRow(ctx, `SELECT answers,completed_at,fingerprint FROM results WHERE inspection_id=$1`, id).
				Scan(&result.Answers, &result.CompletedAt, &stored)
			if err != nil {
				return err
			}
			if !bytes.Equal(stored, fingerprint) {
				return fault.ResultLocked
			}
			return nil
		}
		result.Answers, err = validateResult(snapshot, answers)
		if err != nil {
			return err
		}
		err = tx.QueryRow(ctx, `INSERT INTO results (inspection_id,answers,fingerprint)
    VALUES ($1,$2,$3) RETURNING completed_at`, id, result.Answers, fingerprint).Scan(&result.CompletedAt)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE inspections SET status='completed' WHERE inspection_id=$1`, id)
		created = err == nil
		return err
	})
	return result, created, err
}
