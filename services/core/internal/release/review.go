package release

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"slices"

	"github.com/jackc/pgx/v5"

	"shelfflow.local/core/internal/authoring"
	"shelfflow.local/core/internal/fault"
	"shelfflow.local/core/internal/form"
	"shelfflow.local/core/internal/postgres"
	"shelfflow.local/core/internal/session"
)

// The expected outcomes belong to this versioned scenario set. In particular,
// they are never inferred from the candidate's visible_if or required flags.
const packagingSuite = "packaging-v1"

// Review is read-only. Publishing repeats this check after locking the form.
func (s Service) Review(ctx context.Context, user session.User, reqID, key, id string) (Review, error) {
	draft, err := s.Drafts.Read(ctx, user, reqID, key, id)
	if err != nil {
		return Review{}, err
	}
	var current int
	err = s.DB.QueryRow(ctx, "SELECT COALESCE(current_version,0) FROM forms WHERE store_id=$1 AND form_key=$2",
		user.StoreID, key).Scan(&current)
	if errors.Is(err, pgx.ErrNoRows) {
		return Review{}, fault.NotFound
	}
	if err != nil {
		return Review{}, err
	}
	if draft.BaseVersion == nil || *draft.BaseVersion != current {
		return Review{}, fault.VersionConflict
	}
	return reviewDraft(ctx, s.DB, user.StoreID, draft)
}

func reviewDraft(ctx context.Context, db postgres.Queryer, storeID string, draft authoring.Draft) (Review, error) {
	var previous []byte
	if *draft.BaseVersion > 0 {
		err := db.QueryRow(ctx, "SELECT snapshot FROM releases WHERE store_id=$1 AND form_key=$2 AND version=$3",
			storeID, draft.FormKey, *draft.BaseVersion).Scan(&previous)
		if err != nil {
			return Review{}, err
		}
	}
	return evaluate(storeID, draft, previous)
}

type Review struct {
	ID             string       `json:"review_id"`
	DraftID        string       `json:"draft_id"`
	BaseVersion    int          `json:"base_version"`
	Suite          string       `json:"suite_version"`
	Cases          []ReviewCase `json:"cases"`
	OverrideReason string       `json:"override_reason,omitempty"`
}

type ReviewCase struct {
	Name           string            `json:"name"`
	Answers        map[string]any    `json:"answers"`
	Visible        []string          `json:"visible"`
	Errors         []form.FieldError `json:"errors"`
	ExpectedErrors []form.FieldError `json:"expected_errors"`
	ExpectComment  bool              `json:"expect_comment"`
	Matches        bool              `json:"matches"`
}

func coversPackaging(schema form.Schema) bool {
	return schema.HasField("damaged", "checkbox") && schema.HasField("comment", "text_input")
}

func evaluate(storeID string, draft authoring.Draft, previous []byte) (Review, error) {
	schema, fields := form.Parse(draft.Schema)
	if len(fields) != 0 {
		return Review{}, fault.Validation("invalid_schema", "Проверьте поля и условия формы.", fields)
	}
	review := Review{DraftID: draft.ID, BaseVersion: *draft.BaseVersion, Suite: packagingSuite, Cases: []ReviewCase{}}
	covered := coversPackaging(schema)
	if !covered && len(previous) > 0 {
		base, issues := form.Parse(previous)
		covered = len(issues) == 0 && coversPackaging(base)
	}
	if covered {
		review.Cases = packagingCases(schema)
	}
	// A confirmation for a previous revision, category or store is not reusable.
	// Include the complete examples so changing the suite invalidates old decisions.
	data, err := json.Marshal([]any{storeID, draft.FormKey, draft.Schema, review})
	if err != nil {
		return Review{}, err
	}
	digest := sha256.Sum256(data)
	review.ID = hex.EncodeToString(digest[:])
	return review, nil
}

func packagingCases(schema form.Schema) []ReviewCase {
	cases := []ReviewCase{
		{Name: "unanswered", Answers: map[string]any{}, ExpectedErrors: []form.FieldError{{Path: "/answers/damaged", Code: "required"}}},
		{Name: "intact", Answers: map[string]any{"damaged": false}, ExpectedErrors: []form.FieldError{}},
		{Name: "missing_comment", Answers: map[string]any{"damaged": true}, ExpectComment: true, ExpectedErrors: []form.FieldError{{Path: "/answers/comment", Code: "required"}}},
		{Name: "described", Answers: map[string]any{"damaged": true, "comment": "Помят угол коробки"}, ExpectComment: true, ExpectedErrors: []form.FieldError{}},
	}
	for i := range cases {
		c := &cases[i]
		if schema.HasField("quantity", "number_input") {
			c.Answers["quantity"] = json.Number("8")
		}
		if schema.HasField("expires_on", "date_picker") {
			c.Answers["expires_on"] = "2026-12-23"
		}
		if schema.HasField("weight_g", "number_input") {
			c.Answers["weight_g"] = json.Number("850")
		}
		c.Visible = schema.Visible(c.Answers)
		_, problems := schema.ValidateAnswers(c.Answers)
		c.Errors = append([]form.FieldError{}, problems...)
		c.Matches = slices.Contains(c.Visible, "damaged") && slices.Contains(c.Visible, "comment") == c.ExpectComment && slices.Equal(c.Errors, c.ExpectedErrors)
	}
	return cases
}

func (r *Review) approve(ack *Acknowledgement) error {
	if ack != nil && ack.ReviewID != r.ID {
		return fault.ReviewChanged
	}
	mismatch := slices.ContainsFunc(r.Cases, func(c ReviewCase) bool { return !c.Matches })
	if !mismatch {
		if ack != nil {
			return fault.Invalid
		}
		return nil
	}
	if ack == nil || !ack.Confirmed || ack.Reason == "" {
		return fault.ReviewRequired
	}
	r.OverrideReason = ack.Reason
	return nil
}
