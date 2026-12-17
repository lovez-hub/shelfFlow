package postgres

import (
	"context"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"
)

type Queryer interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}

func Open(ctx context.Context, url string) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, fmt.Errorf("parse database configuration: %w", err)
	}
	cfg.MaxConns = 16
	cfg.MaxConnIdleTime = 5 * time.Minute
	cfg.MaxConnLifetime = time.Hour
	cfg.ConnConfig.ConnectTimeout = 2 * time.Second
	cfg.ConnConfig.RuntimeParams["timezone"] = "UTC"
	return pgxpool.NewWithConfig(ctx, cfg)
}

// Seed adds the two local stores and logins only on the first run. It never
// updates passwords, publishes forms or changes existing inspection history.
func Seed(ctx context.Context, pool *pgxpool.Pool, password string) error {
	return pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO stores (code) VALUES ('primary'), ('secondary') ON CONFLICT DO NOTHING`); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO forms (store_id,form_key,title)
    SELECT store_id,key,title FROM stores CROSS JOIN (VALUES
      ('dairy','Молочная продукция'), ('produce','Овощи')) AS categories(key,title)
    WHERE code IN ('primary','secondary') ON CONFLICT DO NOTHING`); err != nil {
			return err
		}
		for _, u := range []struct{ store, login, role string }{
			{"primary", "manager", "manager"}, {"primary", "manager2", "manager"},
			{"primary", "employee", "employee"}, {"primary", "employee2", "employee"},
			{"secondary", "other-manager", "manager"}, {"secondary", "other-employee", "employee"},
		} {
			var exists bool
			if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT FROM users WHERE login=$1)`, u.login).Scan(&exists); err != nil {
				return err
			}
			if exists {
				continue
			}
			hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
			if err != nil {
				return err
			}
			if _, err = tx.Exec(ctx, `INSERT INTO users (store_id,login,role,password_hash)
     SELECT store_id,$2,$3,$4 FROM stores WHERE code=$1 ON CONFLICT DO NOTHING`,
				u.store, u.login, u.role, string(hash)); err != nil {
				return err
			}
		}
		return nil
	})
}
