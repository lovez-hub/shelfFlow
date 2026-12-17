package inspection

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"

	"github.com/jackc/pgx/v5"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/form"
	"shelfflow.local/core/internal/session"
	"shelfflow.local/core/internal/strict"
)

// OfflineSigner issues proof that an employee could download an active release.
// Authentication and server-side validation are still required at upload.
type OfflineSigner struct{ key [sha256.Size]byte }

// NewOffline derives a separate key for grants from the service secret.
func NewOffline(secret string) OfflineSigner {
	return OfflineSigner{key: sha256.Sum256([]byte("shelfflow.offline.v1\x00" + secret))}
}

func (s OfflineSigner) grant(user session.User, key string, version int, id string) string {
	mac := hmac.New(sha256.New, s.key[:])
	_, _ = fmt.Fprintf(mac, "%s\x00%s\x00%s\x00%d\x00%s", user.StoreID, user.ID, key, version, id)
	return hex.EncodeToString(mac.Sum(nil))
}

// OfflineForm pairs an immutable published schema with its employee-specific grant.
type OfflineForm struct {
	FormKey string          `json:"form_key"`
	Version int             `json:"version"`
	Schema  json.RawMessage `json:"schema"`
	Grant   string          `json:"grant"`
}

// Catalog lists the active releases available to the signed-in employee.
func (s Service) Catalog(ctx context.Context, user session.User) ([]OfflineForm, error) {
	if user.Role != "employee" {
		return nil, fault.Forbidden
	}
	rows, err := s.DB.Query(ctx, `SELECT r.form_key,r.version,r.snapshot,r.release_id
 FROM forms f JOIN releases r ON (r.store_id,r.form_key,r.version)=(f.store_id,f.form_key,f.current_version)
 WHERE f.store_id=$1 ORDER BY f.form_key`, user.StoreID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]OfflineForm, 0, 2)
	for rows.Next() {
		var f OfflineForm
		var id string
		if err := rows.Scan(&f.FormKey, &f.Version, &f.Schema, &id); err != nil {
			return nil, err
		}
		f.Grant = s.Offline.grant(user, f.FormKey, f.Version, id)
		items = append(items, f)
	}
	return items, rows.Err()
}

// OfflineCommand carries the complete result of a line started without a reservation.
type OfflineCommand struct {
	Command
	Version int
	Grant   string
	Answers map[string]any
}

var validGrant = regexp.MustCompile("^[0-9a-f]{64}$")

// ParseOffline validates command structure. Answer checks require the stored release.
func ParseOffline(o map[string]any) (OfflineCommand, error) {
	var c OfflineCommand
	if !strict.Exact(o, "form_key", "delivery_ref", "line_no", "client_schema_version", "version", "grant", "answers") {
		return c, fault.Invalid
	}
	cmd, err := parseLine(o)
	if err != nil {
		return c, err
	}
	c.Command = cmd
	var ok bool
	c.Version, ok = strict.Integer(o["version"])
	c.Grant, _ = o["grant"].(string)
	c.Answers, _ = o["answers"].(map[string]any)
	if !ok || c.Version < 1 || !validGrant.MatchString(c.Grant) || c.Answers == nil {
		return c, fault.Invalid
	}
	return c, nil
}

// ReceiveOffline stores a completed inspection and its result atomically.
// Never trust a client-supplied snapshot or reserve a line on a failed upload.
func (s Service) ReceiveOffline(ctx context.Context, user session.User, id string, c OfflineCommand, fingerprint []byte) (Inspection, bool, error) {
	if user.Role != "employee" {
		return Inspection{}, false, fault.Forbidden
	}
	// Replay before checking today's key. A committed result remains recoverable
	// after key rotation, publication or a response lost at the server boundary.
	if item, stored, err := read(ctx, s.DB, user, id); err == nil {
		if !bytes.Equal(stored, fingerprint) {
			return Inspection{}, false, fault.IDConflict
		}
		return item, false, nil
	} else if !errors.Is(err, pgx.ErrNoRows) {
		return Inspection{}, false, err
	}
	var item Inspection
	created := false
	err := pgx.BeginFunc(ctx, s.DB, func(tx pgx.Tx) error {
		var releaseID string
		var snapshot json.RawMessage
		err := tx.QueryRow(ctx, `SELECT release_id,snapshot FROM releases
 WHERE store_id=$1 AND form_key=$2 AND version=$3`, user.StoreID, c.FormKey, c.Version).Scan(&releaseID, &snapshot)
		if errors.Is(err, pgx.ErrNoRows) {
			return fault.InvalidGrant
		}
		if err != nil {
			return err
		}
		grant := s.Offline.grant(user, c.FormKey, c.Version, releaseID)
		if !hmac.Equal([]byte(grant), []byte(c.Grant)) {
			return fault.InvalidGrant
		}
		clean, err := validateResult(snapshot, c.Answers)
		if err != nil {
			return err
		}
		resultFP, err := user.Fingerprint("/inspections/"+id+"/result", map[string]any{"answers": c.Answers})
		if err != nil {
			return err
		}

		tag, err := tx.Exec(ctx, `INSERT INTO inspections
 (inspection_id,store_id,form_key,delivery_ref,line_no,employee_id,release_id,fingerprint,status)
 VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'completed') ON CONFLICT DO NOTHING`,
			id, user.StoreID, c.FormKey, c.DeliveryRef, c.Line, user.ID, releaseID, fingerprint)
		if err != nil {
			return err
		}
		created = tag.RowsAffected() == 1
		if created {
			if _, err := tx.Exec(ctx, `INSERT INTO results (inspection_id,answers,fingerprint)
 VALUES ($1,$2,$3)`, id, clean, resultFP); err != nil {
				return err
			}
		}
		var stored []byte
		item, stored, err = read(ctx, tx, user, id)
		if errors.Is(err, pgx.ErrNoRows) {
			return collision(ctx, tx, id)
		}
		if err != nil {
			return err
		}
		if !bytes.Equal(stored, fingerprint) {
			return fault.IDConflict
		}
		return nil
	})
	return item, created, err
}

func collision(ctx context.Context, tx pgx.Tx, id string) error {
	var occupied bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT FROM inspections WHERE inspection_id=$1)`, id).Scan(&occupied); err != nil {
		return err
	}
	if occupied {
		return fault.NotFound
	}
	return fault.LineExists
}

func validateResult(snapshot json.RawMessage, answers map[string]any) (json.RawMessage, error) {
	schema, problems := form.Parse(snapshot)
	if len(problems) > 0 {
		return nil, fault.Validation("unsupported_schema", "Обновите приложение для работы с этой формой.", problems)
	}
	clean, issues := schema.ValidateAnswers(answers)
	if len(issues) > 0 {
		return nil, fault.Validation("invalid_answers", "Проверьте выделенные поля.", issues)
	}
	return json.Marshal(clean)
}
