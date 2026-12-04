-- Enforce translation/source redistribution rights at every publication boundary.
-- Existing Facebook posts and card assets are preserved; unverified items are quarantined, never deleted.

CREATE OR REPLACE FUNCTION private.dawah_enforce_translation_rights_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_status_transition boolean;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_status_transition := true;
  ELSE
    v_status_transition := OLD.status IS DISTINCT FROM NEW.status;
  END IF;

  IF NEW.worker_claim_token IS NOT NULL
     OR (v_status_transition AND NEW.status IN ('approved', 'scheduled', 'published')) THEN
    IF NEW.source_rights_verified IS NOT TRUE
       OR nullif(pg_catalog.btrim(coalesce(NEW.rights_evidence_url, '')), '') IS NULL THEN
      RAISE EXCEPTION 'source_rights_verification_required: verified rights and an evidence URL are required before claim, approval, scheduling, or publication'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.dawah_enforce_photocard_rights_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_verified boolean;
  v_evidence text;
BEGIN
  IF NEW.status IN ('approved', 'scheduled', 'published') THEN
    SELECT q.source_rights_verified, q.rights_evidence_url
      INTO v_verified, v_evidence
    FROM private.dawah_content_queue q
    WHERE q.id = NEW.content_id;

    IF NOT FOUND OR v_verified IS NOT TRUE
       OR nullif(pg_catalog.btrim(coalesce(v_evidence, '')), '') IS NULL THEN
      RAISE EXCEPTION 'photocard_source_rights_verification_required'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.dawah_enforce_comment_job_rights_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_verified boolean;
  v_evidence text;
BEGIN
  IF NEW.status IN ('pending', 'processing') THEN
    SELECT q.source_rights_verified, q.rights_evidence_url
      INTO v_verified, v_evidence
    FROM private.dawah_content_queue q
    WHERE q.id = NEW.queue_id;

    IF NOT FOUND OR v_verified IS NOT TRUE
       OR nullif(pg_catalog.btrim(coalesce(v_evidence, '')), '') IS NULL THEN
      RAISE EXCEPTION 'comment_source_rights_verification_required'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.dawah_enforce_translation_rights_gate() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.dawah_enforce_photocard_rights_gate() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.dawah_enforce_comment_job_rights_gate() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.dawah_enforce_translation_rights_gate() TO service_role;
GRANT EXECUTE ON FUNCTION private.dawah_enforce_photocard_rights_gate() TO service_role;
GRANT EXECUTE ON FUNCTION private.dawah_enforce_comment_job_rights_gate() TO service_role;

DROP TRIGGER IF EXISTS dawah_translation_rights_gate ON private.dawah_content_queue;
CREATE TRIGGER dawah_translation_rights_gate
BEFORE INSERT OR UPDATE ON private.dawah_content_queue
FOR EACH ROW EXECUTE FUNCTION private.dawah_enforce_translation_rights_gate();

DROP TRIGGER IF EXISTS dawah_photocard_rights_gate ON private.dawah_photocards;
CREATE TRIGGER dawah_photocard_rights_gate
BEFORE INSERT OR UPDATE ON private.dawah_photocards
FOR EACH ROW EXECUTE FUNCTION private.dawah_enforce_photocard_rights_gate();

DROP TRIGGER IF EXISTS dawah_comment_job_rights_gate ON private.dawah_comment_jobs;
CREATE TRIGGER dawah_comment_job_rights_gate
BEFORE INSERT OR UPDATE ON private.dawah_comment_jobs
FOR EACH ROW EXECUTE FUNCTION private.dawah_enforce_comment_job_rights_gate();

CREATE OR REPLACE FUNCTION public.dawah_auto_card_pending(p_limit integer DEFAULT 3)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', q.id,
    'sequence_no', q.sequence_no,
    'content_type', q.content_type,
    'source_name', q.source_name,
    'arabic', q.arabic_text,
    'bismillah', q.bismillah_text,
    'arabic_source', q.arabic_source,
    'arabic_source_version', q.arabic_source_version,
    'arabic_source_sha256', q.arabic_source_sha256,
    'bengali', q.bengali_translation,
    'translation_source', q.translation_source,
    'footnotes', q.footnotes,
    'reference', q.reference_text,
    'hash', private.dawah_card_content_hash(q)
  ) ORDER BY
    CASE q.source_name
      WHEN 'Quran' THEN 1
      WHEN 'Sahih al-Bukhari' THEN 2
      WHEN 'Jami at-Tirmidhi' THEN 3
      ELSE 4
    END,
    q.sequence_no), '[]'::jsonb)
  FROM (
    SELECT q0.*
    FROM private.dawah_content_queue q0
    WHERE q0.status IN ('pending_approval','approved')
      AND q0.content_type IN ('quran','hadith')
      AND nullif(pg_catalog.btrim(q0.bengali_translation),'') IS NOT NULL
      AND nullif(pg_catalog.btrim(q0.translation_source),'') IS NOT NULL
      AND nullif(pg_catalog.btrim(q0.reference_text),'') IS NOT NULL
      AND q0.source_rights_verified IS TRUE
      AND nullif(pg_catalog.btrim(q0.rights_evidence_url),'') IS NOT NULL
      AND q0.arabic_source_verified IS TRUE
      AND nullif(pg_catalog.btrim(q0.arabic_source_evidence_url),'') IS NOT NULL
      AND (
        (
          q0.content_type='quran'
          AND q0.source_name='Quran'
          AND q0.sequence_no >= coalesce(
            (SELECT s.next_sequence FROM public.autopost_slots s WHERE s.id='quran_stream'),1
          )
          AND q0.arabic_source_version='Uthmani 1.1'
          AND q0.arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af'
          AND nullif(pg_catalog.btrim(q0.explanation_one),'') IS NOT NULL
        )
        OR
        (
          q0.content_type='hadith'
          AND (
            (q0.source_name='Sahih al-Bukhari' AND q0.sequence_no >= coalesce(
              (SELECT s.next_sequence FROM public.autopost_slots s WHERE s.id='bukhari'),1
            ))
            OR
            (q0.source_name='Jami at-Tirmidhi' AND q0.sequence_no >= coalesce(
              (SELECT s.next_sequence FROM public.autopost_slots s WHERE s.id='tirmidhi'),1
            ))
          )
          AND nullif(pg_catalog.btrim(q0.explanation_one),'') IS NOT NULL
          AND nullif(pg_catalog.btrim(q0.explanation_two),'') IS NOT NULL
        )
      )
      AND NOT EXISTS (
        SELECT 1 FROM private.dawah_photocards c
        WHERE c.content_id=q0.id
          AND c.status IN ('approved','scheduled','published')
          AND c.content_hash=private.dawah_card_content_hash(q0)
      )
    ORDER BY
      CASE q0.source_name
        WHEN 'Quran' THEN 1
        WHEN 'Sahih al-Bukhari' THEN 2
        WHEN 'Jami at-Tirmidhi' THEN 3
        ELSE 4
      END,
      q0.sequence_no
    LIMIT least(greatest(coalesce(p_limit,3),1),5)
  ) q;
$function$;

CREATE OR REPLACE FUNCTION public.dawah_worker_card_for_queue(p_queue_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce((
    SELECT pg_catalog.jsonb_build_object(
      'card_id', c.id, 'png_path', c.png_path, 'jpg_path', c.jpg_path,
      'size_key', c.size_key, 'approved_at', c.approved_at,
      'arabic', q.arabic_text, 'bengali', q.bengali_translation, 'reference', q.reference_text,
      'footnotes', q.footnotes, 'translation_source', q.translation_source,
      'source_links', q.source_links, 'card_text', q.card_text,
      'commentary', q.commentary, 'content_type', q.content_type,
      'source_name', q.source_name,
      'bismillah', q.bismillah_text, 'arabic_source', q.arabic_source,
      'source_rights_verified', q.source_rights_verified,
      'rights_evidence_url', q.rights_evidence_url,
      'arabic_source_verified', q.arabic_source_verified,
      'arabic_source_evidence_url', q.arabic_source_evidence_url,
      'arabic_source_version', q.arabic_source_version,
      'arabic_source_sha256', q.arabic_source_sha256
    )
    FROM private.dawah_photocards c
    JOIN private.dawah_content_queue q ON q.id = c.content_id
    WHERE c.content_id = p_queue_id
      AND c.status = 'approved'
      AND c.png_path IS NOT NULL
      AND c.content_hash = private.dawah_card_content_hash(q)
      AND q.source_rights_verified IS TRUE
      AND nullif(pg_catalog.btrim(q.rights_evidence_url),'') IS NOT NULL
      AND q.arabic_source_verified IS TRUE
      AND nullif(pg_catalog.btrim(q.arabic_source_evidence_url),'') IS NOT NULL
      AND (
        (q.content_type='quran'
          AND q.arabic_source_version='Uthmani 1.1'
          AND q.arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af')
        OR
        (q.content_type='hadith'
          AND q.source_name IN ('Sahih al-Bukhari','Jami at-Tirmidhi')
          AND nullif(pg_catalog.btrim(q.explanation_one),'') IS NOT NULL
          AND nullif(pg_catalog.btrim(q.explanation_two),'') IS NOT NULL)
      )
    ORDER BY c.approved_at DESC NULLS LAST
    LIMIT 1
  ), '{}'::jsonb);
$function$;

-- Quarantine the already-created Facebook post whose confirmation did not complete.
UPDATE private.dawah_content_queue
SET status = 'needs_reconciliation',
    worker_claim_token = NULL,
    worker_claimed_at = NULL,
    scheduled_at = NULL,
    error_message = 'Facebook post ID is recorded, but confirmation did not complete. Rights evidence is missing; verify the existing Page post and source permissions. Do not retry or repost.',
    updated_at = pg_catalog.now()
WHERE id = '041122b3-15d6-4a1d-9566-af1094b407c5'
  AND external_post_id = '1474802262379886_122104337637564645'
  AND status IN ('approved','scheduled');

UPDATE private.dawah_slot_runs
SET status = 'needs_reconciliation',
    error = 'Facebook post exists; source-rights evidence is missing and confirmation did not complete. Do not retry.',
    last_reason = 'Rights verification and Page-post reconciliation required',
    completed_at = coalesce(completed_at, pg_catalog.now()),
    updated_at = pg_catalog.now()
WHERE queue_id = '041122b3-15d6-4a1d-9566-af1094b407c5'
  AND facebook_post_id = '1474802262379886_122104337637564645'
  AND status <> 'published';

INSERT INTO private.dawah_reconciliation_log(queue_id, slot_run_id, event, facebook_post_id, detail, actor)
SELECT r.queue_id, r.id, 'rights_gate_review_required',
       r.facebook_post_id,
       'A Facebook post ID exists but source-rights evidence is missing. Post confirmation failed; preserve the existing post and do not retry until owner review.',
       'system'
FROM private.dawah_slot_runs r
WHERE r.queue_id = '041122b3-15d6-4a1d-9566-af1094b407c5'
  AND r.facebook_post_id = '1474802262379886_122104337637564645'
  AND NOT EXISTS (
    SELECT 1 FROM private.dawah_reconciliation_log l
    WHERE l.queue_id = r.queue_id
      AND l.event = 'rights_gate_review_required'
  );

-- Return other unposted, unverified approvals to human review without deleting content.
UPDATE private.dawah_content_queue
SET status = 'pending_approval',
    reviewed_by = NULL,
    reviewed_at = NULL,
    review_method = NULL,
    scheduled_at = NULL,
    worker_claim_token = NULL,
    worker_claimed_at = NULL,
    error_message = 'Publication held: source redistribution rights are not verified. Add a valid rights-evidence URL and complete human review before approval.',
    updated_at = pg_catalog.now()
WHERE status IN ('approved','scheduled')
  AND external_post_id IS NULL
  AND (
    source_rights_verified IS NOT TRUE
    OR nullif(pg_catalog.btrim(coalesce(rights_evidence_url,'')), '') IS NULL
  );

-- Pending comments for the quarantined post are held as failed, not discarded or retried.
UPDATE private.dawah_comment_jobs
SET status = 'failed',
    last_error = 'Held: parent post requires source-rights verification and reconciliation. Do not retry automatically.',
    locked_until = NULL,
    updated_at = pg_catalog.now()
WHERE queue_id = '041122b3-15d6-4a1d-9566-af1094b407c5'
  AND status IN ('pending','processing');
