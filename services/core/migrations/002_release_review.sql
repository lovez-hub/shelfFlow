-- Keep rollback reasons exclusive to restores. Legacy releases have no review.
BEGIN;
SET LOCAL lock_timeout = '5s';
ALTER TABLE releases ADD COLUMN IF NOT EXISTS review jsonb
    CHECK (review IS NULL OR (
        draft_id IS NOT NULL
        AND jsonb_typeof(review) = 'object'
        AND review ?& ARRAY['draft_id','base_version','suite_version','review_id','cases']
        AND review->>'draft_id' = draft_id::text
        AND (review->>'base_version')::bigint = version - 1
        AND (NOT review ? 'override_reason'
             OR char_length(btrim(review->>'override_reason')) BETWEEN 1 AND 400)
    ));
COMMIT;
