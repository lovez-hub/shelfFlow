package release

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"shelfflow.local/core/internal/authoring"
	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/page"
	"shelfflow.local/core/internal/postgres"
	"shelfflow.local/core/internal/session"
)

type DraftReader interface {
	Read(context.Context, session.User, string, string, string) (authoring.Draft, error)
}

type Service struct {
	DB     *pgxpool.Pool
	Drafts DraftReader
}

type Release struct {
	ID             string          `json:"release_id"`
	FormKey        string          `json:"form_key"`
	Version        int             `json:"version"`
	Schema         json.RawMessage `json:"schema"`
	PublishedBy    string          `json:"published_by"`
	PublishedAt    time.Time       `json:"published_at"`
	DraftID        *string         `json:"draft_id,omitempty"`
	RestoreVersion *int            `json:"restore_version,omitempty"`
	Reason         *string         `json:"reason,omitempty"`
	Review         json.RawMessage `json:"review,omitempty"`
}

const columns = `release_id,form_key,version,snapshot,published_by,published_at,draft_id,restore_version,reason,review`

func scan(row pgx.Row) (Release, error) {
	var r Release
	err := row.Scan(&r.ID, &r.FormKey, &r.Version, &r.Schema, &r.PublishedBy, &r.PublishedAt, &r.DraftID, &r.RestoreVersion, &r.Reason, &r.Review)
	return r, err
}

func (s Service) List(ctx context.Context, user session.User, key string, w page.Window) (page.Page[Release], error) {
	rows, err := s.DB.Query(ctx, `SELECT `+columns+` FROM releases WHERE store_id=$1 AND form_key=$2
 AND ($3::bigint=0 OR version<$3) ORDER BY version DESC LIMIT $4`, user.StoreID, key, w.After.Version, w.Limit+1)
	if err != nil {
		return page.Page[Release]{}, err
	}
	defer rows.Close()
	items := make([]Release, 0, w.Limit+1)
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return page.Page[Release]{}, err
		}
		items = append(items, item)
	}
	return page.Finish(w, items, func(r Release) page.Key { return page.Key{Version: r.Version} }), rows.Err()
}

func (s Service) Get(ctx context.Context, user session.User, key, id string) (Release, error) {
	r, err := scan(s.DB.QueryRow(ctx, `SELECT `+columns+` FROM releases WHERE store_id=$1 AND form_key=$2 AND release_id=$3`, user.StoreID, key, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return r, fault.NotFound
	}
	return r, err
}

// replay checks the scope before comparing the command. A collision with a
// different store or category never exposes that resource.
func replay(ctx context.Context, db postgres.Queryer, user session.User, key, id string, fingerprint []byte) (Release, bool, error) {
	var scope bool
	var stored []byte
	err := db.QueryRow(ctx, `SELECT store_id=$1 AND form_key=$2,fingerprint FROM releases WHERE release_id=$3`,
		user.StoreID, key, id).Scan(&scope, &stored)
	if errors.Is(err, pgx.ErrNoRows) {
		return Release{}, false, nil
	}
	if err != nil {
		return Release{}, false, err
	}
	if !scope {
		return Release{}, false, fault.NotFound
	}
	if !bytes.Equal(stored, fingerprint) {
		return Release{}, false, fault.IDConflict
	}
	r, err := scan(db.QueryRow(ctx, `SELECT `+columns+` FROM releases WHERE release_id=$1 AND store_id=$2 AND form_key=$3`, id, user.StoreID, key))
	return r, true, err
}

// Create reads authoring outside the transaction. Only the form row serializes
// publication, restoration and selection of a snapshot for a new inspection.
func (s Service) Create(ctx context.Context, user session.User, reqID, key, id string, c Command, fingerprint []byte) (Release, bool, error) {
	if r, found, err := replay(ctx, s.DB, user, key, id, fingerprint); err != nil || found {
		return r, false, err
	}
	var snapshot json.RawMessage
	var draft authoring.Draft
	if c.DraftID != "" {
		var err error
		draft, err = s.Drafts.Read(ctx, user, reqID, key, c.DraftID)
		if err != nil {
			return Release{}, false, err
		}
		if draft.BaseVersion == nil || *draft.BaseVersion != c.Expected {
			return Release{}, false, fault.VersionConflict
		}
		snapshot = draft.Schema
	}

	var result Release
	created := false
	err := pgx.BeginFunc(ctx, s.DB, func(tx pgx.Tx) error {
		var current int
		err := tx.QueryRow(ctx, `SELECT COALESCE(current_version,0) FROM forms
    WHERE store_id=$1 AND form_key=$2 FOR UPDATE`, user.StoreID, key).Scan(&current)
		if errors.Is(err, pgx.ErrNoRows) {
			return fault.NotFound
		}
		if err != nil {
			return err
		}
		if r, found, err := replay(ctx, tx, user, key, id, fingerprint); err != nil || found {
			result = r
			return err
		}
		if current != c.Expected {
			return fault.VersionConflict
		}
		var report json.RawMessage
		if c.DraftID != "" {
			review, err := reviewDraft(ctx, tx, user.StoreID, draft)
			if err != nil {
				return err
			}
			if err := review.approve(c.Acknowledgement); err != nil {
				return err
			}
			if len(review.Cases) > 0 {
				report, err = json.Marshal(review)
				if err != nil {
					return err
				}
			}
		} else {
			if c.Restore >= current {
				return fault.Invalid
			}
			err = tx.QueryRow(ctx, `SELECT snapshot FROM releases WHERE store_id=$1 AND form_key=$2 AND version=$3`,
				user.StoreID, key, c.Restore).Scan(&snapshot)
			if errors.Is(err, pgx.ErrNoRows) {
				return fault.NotFound
			}
			if err != nil {
				return err
			}
		}
		result, err = scan(tx.QueryRow(ctx, `INSERT INTO releases
   (release_id,store_id,form_key,version,snapshot,published_by,draft_id,restore_version,reason,fingerprint,review)
   VALUES ($1,$2,$3,$4,$5,$6,NULLIF($7,'')::uuid,NULLIF($8::bigint,0),NULLIF($9,''),$10,$11)
   ON CONFLICT (release_id) DO NOTHING RETURNING `+columns,
			id, user.StoreID, key, current+1, snapshot, user.ID, c.DraftID, c.Restore, c.Reason, fingerprint, report))
		if errors.Is(err, pgx.ErrNoRows) {
			return fault.NotFound
		} // Another scope reserved the UUID.
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE forms SET current_version=$3 WHERE store_id=$1 AND form_key=$2`,
			user.StoreID, key, current+1)
		created = err == nil
		return err
	})
	return result, created, err
}
