-- Recover the already-recorded legacy text-only Facebook post ID.
-- This is reconciliation only: it never creates, deletes, or retries a Facebook post.

WITH evidence AS (
  SELECT r.queue_id, r.id AS slot_run_id, r.facebook_post_id
  FROM private.dawah_slot_runs r
  WHERE r.queue_id = '8d6cc66e-f1ec-487f-972a-6e6160fa5716'
    AND r.facebook_post_id = '1474802262379886_122096498295564645'
    AND r.status = 'needs_reconciliation'
  ORDER BY r.claimed_at DESC
  LIMIT 1
)
UPDATE private.dawah_content_queue q
SET external_post_id = e.facebook_post_id,
    status = 'needs_reconciliation',
    scheduled_at = NULL,
    worker_claim_token = NULL,
    worker_claimed_at = NULL,
    error_message = 'Make execution recorded a successful text-only Facebook post, but the queue had no card and publish confirmation was not completed. Preserve the existing post; verify source rights and reconcile before any retry.',
    updated_at = pg_catalog.now()
FROM evidence e
WHERE q.id = e.queue_id
  AND q.status = 'failed'
  AND q.external_post_id IS NULL;

INSERT INTO private.dawah_reconciliation_log(
  queue_id, slot_run_id, event, facebook_post_id, detail, actor
)
SELECT e.queue_id, e.slot_run_id, 'legacy_post_id_recovered', e.facebook_post_id,
       'Recovered the successful Facebook post ID from recorded Make slot-run evidence. This is not a new post; preserve it and reconcile rights/queue status.',
       'system'
FROM (
  SELECT r.queue_id, r.id AS slot_run_id, r.facebook_post_id
  FROM private.dawah_slot_runs r
  WHERE r.queue_id = '8d6cc66e-f1ec-487f-972a-6e6160fa5716'
    AND r.facebook_post_id = '1474802262379886_122096498295564645'
    AND r.status = 'needs_reconciliation'
  ORDER BY r.claimed_at DESC
  LIMIT 1
) e
WHERE NOT EXISTS (
  SELECT 1
  FROM private.dawah_reconciliation_log l
  WHERE l.queue_id = e.queue_id
    AND l.event = 'legacy_post_id_recovered'
);
