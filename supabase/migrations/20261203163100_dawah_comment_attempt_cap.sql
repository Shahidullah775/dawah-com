CREATE OR REPLACE FUNCTION private.dawah_claim_comment_job()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  j record;
  tok uuid := pg_catalog.gen_random_uuid();
  v_recovered boolean;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM private.dawah_settings WHERE automation_enabled = true
  ) THEN
    RETURN pg_catalog.jsonb_build_object('status', 'paused');
  END IF;

  UPDATE private.dawah_comment_jobs
  SET status = 'failed',
      last_error = coalesce(nullif(last_error, ''), 'Maximum comment attempts reached; manual reconciliation required'),
      locked_until = NULL,
      updated_at = pg_catalog.now()
  WHERE status IN ('pending', 'processing')
    AND attempts >= 5
    AND external_comment_id IS NULL
    AND (status = 'pending' OR locked_until < pg_catalog.now());

  SELECT * INTO j
  FROM private.dawah_comment_jobs
  WHERE ((status = 'pending' AND due_at <= pg_catalog.now())
      OR (status = 'processing' AND locked_until < pg_catalog.now()))
    AND (external_comment_id IS NOT NULL OR attempts < 5)
  ORDER BY due_at, id
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status', 'empty');
  END IF;

  IF nullif(pg_catalog.btrim(coalesce(j.external_comment_id, '')), '') IS NOT NULL THEN
    UPDATE private.dawah_comment_jobs
    SET status = 'processing',
        locked_until = pg_catalog.now() + interval '10 minutes',
        updated_at = pg_catalog.now()
    WHERE id = j.id
      AND status IN ('pending', 'processing');

    v_recovered := private.dawah_finish_comment_job(j.id, j.external_comment_id, NULL);
    RETURN pg_catalog.jsonb_build_object(
      'status', CASE WHEN v_recovered THEN 'already_posted' ELSE 'needs_reconciliation' END,
      'job_id', j.id,
      'external_comment_id', j.external_comment_id
    );
  END IF;

  UPDATE private.dawah_comment_jobs
  SET status = 'processing',
      attempts = attempts + 1,
      locked_until = pg_catalog.now() + interval '10 minutes',
      updated_at = pg_catalog.now()
  WHERE id = j.id;

  RETURN pg_catalog.jsonb_build_object(
    'status', 'claimed',
    'job_id', j.id,
    'queue_id', j.queue_id,
    'facebook_post_id', j.facebook_post_id,
    'comment_number', j.comment_number,
    'comment_text', j.comment_text,
    'attempts', j.attempts + 1
  );
END;
$function$;