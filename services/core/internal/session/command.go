package session

import (
	"crypto/sha256"
	"encoding/json"
)

// Fingerprint is computed from a validated, duplicate-free object. Marshal
// sorts its keys recursively while preserving array order and JSON types.
func (u User) Fingerprint(path string, body map[string]any) ([]byte, error) {
	data, err := json.Marshal([]any{u.StoreID, u.ID, "PUT", path, body})
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256(data)
	return sum[:], nil
}
