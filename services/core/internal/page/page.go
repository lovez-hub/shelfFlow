// Package page provides opaque keyset cursors bound to one session, route and filter set.
package page

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net/url"
	"slices"
	"strconv"

	"shelfflow.local/core/internal/fault"
)

type Key struct {
	Version int    `json:"v,omitempty"`
	Micros  int64  `json:"t,omitempty"`
	ID      string `json:"i,omitempty"`
}

type Window struct {
	Limit int
	After Key
	key   [sha256.Size]byte
}

type Page[T any] struct {
	Items      []T     `json:"items"`
	NextCursor *string `json:"next_cursor"`
}

// Signer derives a separate key for Go cursors from the deployment secret.
type Signer struct {
	key [sha256.Size]byte
}

func NewSigner(secret string) Signer {
	return Signer{key: sha256.Sum256([]byte("shelfflow.cursor.v1\x00" + secret))}
}

func (s Signer) Parse(params url.Values, scope string, allowed ...string) (Window, error) {
	w := Window{Limit: 20}
	filters := url.Values{}
	for name, values := range params {
		if len(values) != 1 || values[0] == "" {
			return w, fault.BadRequest
		}
		switch name {
		case "limit":
			n, err := strconv.Atoi(values[0])
			if err != nil || n < 1 || n > 50 || strconv.Itoa(n) != values[0] {
				return w, fault.BadRequest
			}
			w.Limit = n
		case "cursor":
		default:
			if !slices.Contains(allowed, name) {
				return w, fault.BadRequest
			}
			filters[name] = values
		}
	}
	mac := hmac.New(sha256.New, s.key[:])
	mac.Write([]byte(scope + "?" + filters.Encode()))
	mac.Sum(w.key[:0])
	if cursor := params.Get("cursor"); cursor != "" {
		if len(cursor) > base64.RawURLEncoding.EncodedLen(512) {
			return w, fault.BadRequest
		}
		data, err := base64.RawURLEncoding.Strict().DecodeString(cursor)
		if err != nil || len(data) <= sha256.Size || base64.RawURLEncoding.EncodeToString(data) != cursor {
			return w, fault.BadRequest
		}
		body := data[sha256.Size:]
		if !hmac.Equal(data[:sha256.Size], w.sign(body)) || json.Unmarshal(body, &w.After) != nil {
			return w, fault.BadRequest
		}
	}
	return w, nil
}

func (w Window) sign(body []byte) []byte {
	mac := hmac.New(sha256.New, w.key[:])
	mac.Write(body)
	return mac.Sum(nil)
}

// Finish trims the lookahead row. The next page starts after the last returned item.
func Finish[T any](w Window, items []T, key func(T) Key) Page[T] {
	if len(items) <= w.Limit {
		return Page[T]{Items: items}
	}
	items = items[:w.Limit]
	data, err := json.Marshal(key(items[len(items)-1]))
	if err != nil {
		panic(err)
	} // Key contains only strings and integers.
	cursor := base64.RawURLEncoding.EncodeToString(append(w.sign(data), data...))
	return Page[T]{Items: items, NextCursor: &cursor}
}
