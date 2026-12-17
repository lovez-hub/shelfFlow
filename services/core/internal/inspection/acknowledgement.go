package inspection

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/session"
)

type Acknowledgement struct {
	By string    `json:"acknowledged_by"`
	At time.Time `json:"acknowledged_at"`
}

// Only the first reader is recorded. Replaying a lost response, even from a
// second manager, returns that receipt without changing either actor or time.
func (s Service) Acknowledge(ctx context.Context, user session.User, id string) (Acknowledgement, bool, error) {
	var receipt Acknowledgement
	if user.Role != "manager" {
		return receipt, false, fault.Forbidden
	}
	created := false
	err := pgx.BeginFunc(ctx, s.DB, func(tx pgx.Tx) error {
		var state string
		err := tx.QueryRow(ctx, `SELECT `+packageState+baseJoins+resultJoin+`
 WHERE i.inspection_id=$1 AND i.store_id=$2`, id, user.StoreID).Scan(&state)
		if errors.Is(err, pgx.ErrNoRows) {
			return fault.NotFound
		}
		if err != nil {
			return err
		}
		if state != "damaged" {
			return fault.NoDamage
		}

		// Completed results cannot change. The primary key serializes competing
		// readers, and a fresh READ COMMITTED statement sees the winning row.
		tag, err := tx.Exec(ctx, `INSERT INTO inspection_acknowledgements
    (inspection_id, store_id, acknowledged_by) VALUES ($1,$2,$3)
    ON CONFLICT (inspection_id) DO NOTHING`, id, user.StoreID, user.ID)
		if err != nil {
			return err
		}
		created = tag.RowsAffected() == 1
		return tx.QueryRow(ctx, `SELECT acknowledged_by,acknowledged_at
 FROM inspection_acknowledgements WHERE inspection_id=$1 AND store_id=$2`,
			id, user.StoreID).Scan(&receipt.By, &receipt.At)
	})
	return receipt, created, err
}
