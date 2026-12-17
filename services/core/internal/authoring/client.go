package authoring

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"

	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/session"
)

type Client struct {
	url, token string
	http       *http.Client
}

func New(url, token string) *Client {
	return &Client{url: strings.TrimSuffix(url, "/"), token: token, http: &http.Client{
		Timeout: 2 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

// Ready checks the public readiness endpoint without sending service credentials.
func (c *Client) Ready(ctx context.Context) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.url+"/readyz", nil)
	if err != nil {
		return err
	}
	res, err := c.http.Do(req)
	if err != nil {
		return err
	}
	body, err := io.ReadAll(io.LimitReader(res.Body, 1025))
	closeErr := res.Body.Close()
	var result struct {
		Status string `json:"status"`
	}
	if err != nil || closeErr != nil || res.StatusCode != http.StatusOK || len(body) > 1024 ||
		json.Unmarshal(body, &result) != nil || result.Status != "ok" {
		return fault.Unavailable
	}
	return nil
}

type Draft struct {
	ID          string          `json:"draft_id"`
	FormKey     string          `json:"form_key"`
	BaseVersion *int            `json:"base_version"`
	Schema      json.RawMessage `json:"schema"`
}

func (c *Client) Read(ctx context.Context, user session.User, reqID, key, id string) (Draft, error) {
	var draft Draft
	_, data, err := c.Do(ctx, user, reqID, "GET", key, id, "", nil)
	if err != nil {
		return draft, err
	}
	if err = json.Unmarshal(data, &draft); err != nil || draft.ID != id || draft.FormKey != key || draft.BaseVersion == nil {
		return Draft{}, fault.Unavailable
	}
	return draft, nil
}

// Do creates a new request using only server-derived identity and validated route segments.
func (c *Client) Do(ctx context.Context, user session.User, reqID, method, key, id, query string, body []byte) (int, json.RawMessage, error) {
	url := c.url + "/internal/v1/stores/" + user.StoreID + "/forms/" + key + "/drafts"
	if id != "" {
		url += "/" + id
	}
	req, err := http.NewRequestWithContext(ctx, method, url, bytes.NewReader(body))
	if err != nil {
		return 0, nil, err
	}
	req.URL.RawQuery = query
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("X-Actor-ID", user.ID)
	req.Header.Set("X-Request-ID", reqID)
	req.Header.Set("Content-Type", "application/json")
	res, err := c.http.Do(req)
	if err != nil {
		return 0, nil, fault.Unavailable
	}
	// A single page contains up to 50 full revisions, including JSON escaping.
	const maxResponse = 16 << 20
	data, err := io.ReadAll(io.LimitReader(res.Body, maxResponse+1))
	closeErr := res.Body.Close()
	if err != nil || closeErr != nil || len(data) > maxResponse || !json.Valid(data) {
		return 0, nil, fault.Unavailable
	}
	switch res.StatusCode {
	case http.StatusOK, http.StatusCreated:
		return res.StatusCode, data, nil
	case 400, 404, 409, 413, 422:
		var problem fault.Error
		if json.Unmarshal(data, &problem) == nil && problem.Code != "" && problem.Message != "" {
			problem.Status = res.StatusCode
			return 0, nil, &problem
		}
	}
	return 0, nil, fault.Unavailable
}
