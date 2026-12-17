package session

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"

	"shelfflow.local/core/internal/fault"
)

type User struct {
	ID      string `json:"id"`
	StoreID string `json:"store_id"`
	Role    string `json:"role"`
}

type Session struct {
	Token     string    `json:"token"`
	ExpiresAt time.Time `json:"expires_at"`
	User      User      `json:"user"`
}

func digest(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

func Login(ctx context.Context, db *pgxpool.Pool, login, password string) (Session, error) {
	var s Session
	var hash string
	err := db.QueryRow(ctx, `SELECT user_id,store_id,role,password_hash FROM users WHERE login=$1 AND active`, login).
		Scan(&s.User.ID, &s.User.StoreID, &s.User.Role, &hash)
	if errors.Is(err, pgx.ErrNoRows) {
		return s, fault.Unauthorized
	}
	if err != nil {
		return s, err
	}
	if len(password) > 72 || bcrypt.CompareHashAndPassword([]byte(hash), []byte(password)) != nil {
		return s, fault.Unauthorized
	}
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		return s, err
	}
	s.Token = base64.RawURLEncoding.EncodeToString(raw)
	err = db.QueryRow(ctx, `INSERT INTO sessions (token_hash,user_id,expires_at)
 VALUES ($1,$2,now()+interval '8 hours') RETURNING expires_at`, digest(s.Token), s.User.ID).Scan(&s.ExpiresAt)
	return s, err
}

func Authenticate(ctx context.Context, db *pgxpool.Pool, token string) (User, error) {
	var user User
	if token == "" {
		return user, fault.Unauthorized
	}
	err := db.QueryRow(ctx, `SELECT user_id,store_id,role FROM sessions JOIN users USING (user_id)
 WHERE token_hash=$1 AND expires_at>now() AND revoked_at IS NULL AND active`, digest(token)).
		Scan(&user.ID, &user.StoreID, &user.Role)
	if errors.Is(err, pgx.ErrNoRows) {
		return user, fault.Unauthorized
	}
	return user, err
}

func Revoke(ctx context.Context, db *pgxpool.Pool, token string) error {
	_, err := db.Exec(ctx, `UPDATE sessions SET revoked_at=now() WHERE token_hash=$1 AND revoked_at IS NULL`, digest(token))
	return err
}
