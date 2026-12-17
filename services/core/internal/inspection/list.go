package inspection

import (
	"context"
	"fmt"
	"net/url"
	"time"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/page"
	"shelfflow.local/core/internal/session"
	"shelfflow.local/core/internal/strict"
)

// List builds clauses solely from known column names. Parameterizing the
// optional filters separately keeps the employee index usable on hot queries.
func (s Service) List(ctx context.Context, user session.User, q url.Values, w page.Window) (page.Page[Summary], error) {
	var empty page.Page[Summary]
	manager := user.Role == "manager"
	fields, joins := summary, baseJoins
	if manager {
		fields += managerFields
		joins += resultJoin + receiptJoin
	}
	query := `SELECT ` + fields + joins + ` WHERE i.store_id=$1`
	args := []any{user.StoreID}
	add := func(column, value string) {
		args = append(args, value)
		query += fmt.Sprintf(" AND i.%s=$%d", column, len(args))
	}
	if !manager {
		add("employee_id", user.ID)
	}
	if v := q.Get("form_key"); v != "" {
		if !strict.FormKey(v) {
			return empty, fault.BadRequest
		}
		add("form_key", v)
	}
	if v := q.Get("delivery_ref"); v != "" {
		if !delivery.MatchString(v) {
			return empty, fault.BadRequest
		}
		add("delivery_ref", v)
	}
	if v := q.Get("status"); v != "" {
		if v != "in_progress" && v != "completed" {
			return empty, fault.BadRequest
		}
		add("status", v)
	}
	if state := q.Get("package_state"); state != "" {
		if !manager {
			return empty, fault.Forbidden
		}
		switch state {
		case "damaged":
			// Allow the planner to use the partial index before the page limit.
			query += ` AND a.answers @> '{"damaged":true}'::jsonb`
		case "intact", "not_asked", "unanswered":
		default:
			return empty, fault.BadRequest
		}
		args = append(args, state)
		query += fmt.Sprintf(" AND (%s)=$%d", packageState, len(args))
	}
	if w.After.ID != "" {
		args = append(args, time.UnixMicro(w.After.Micros), w.After.ID)
		query += fmt.Sprintf(" AND (i.started_at,i.inspection_id)<($%d,$%d)", len(args)-1, len(args))
	}
	args = append(args, w.Limit+1)
	query += fmt.Sprintf(" ORDER BY i.started_at DESC,i.inspection_id DESC LIMIT $%d", len(args))
	rows, err := s.DB.Query(ctx, query, args...)
	if err != nil {
		return empty, err
	}
	defer rows.Close()
	items := make([]Summary, 0, w.Limit+1)
	for rows.Next() {
		var i Summary
		if err = rows.Scan(i.destinations(manager)...); err != nil {
			return empty, err
		}
		items = append(items, i)
	}
	return page.Finish(w, items, func(i Summary) page.Key { return page.Key{Micros: i.StartedAt.UnixMicro(), ID: i.ID} }), rows.Err()
}
