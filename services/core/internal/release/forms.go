package release

import (
	"context"

	"shelfflow.local/core/internal/session"
)

type Form struct {
	Key     string `json:"form_key"`
	Title   string `json:"title"`
	Version int    `json:"current_version"`
}

func (s Service) Forms(ctx context.Context, user session.User) ([]Form, error) {
	rows, err := s.DB.Query(ctx, `SELECT form_key,title,COALESCE(current_version,0) FROM forms
 WHERE store_id=$1 AND ($2 OR current_version IS NOT NULL) ORDER BY form_key`, user.StoreID, user.Role == "manager")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]Form, 0, 2)
	for rows.Next() {
		var f Form
		if err := rows.Scan(&f.Key, &f.Title, &f.Version); err != nil {
			return nil, err
		}
		items = append(items, f)
	}
	return items, rows.Err()
}
