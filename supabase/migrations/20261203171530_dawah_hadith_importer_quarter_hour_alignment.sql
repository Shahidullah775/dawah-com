-- Align the 15-minute hadith import retry window to pg_cron quarter-hour ticks.
-- Using now() + 15 minutes caused a few seconds of drift after each HTTP invocation,
-- so the next cron run arrived just before next_run_at and skipped the collection.

CREATE OR REPLACE FUNCTION public.dawah_hadith_auto_import_finish(
  p_collection text,
  p_number integer,
  p_token uuid,
  p_outcome text,
  p_source_url text,
  p_detail text DEFAULT NULL::text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_advance boolean;
BEGIN
  IF p_outcome NOT IN ('staged','skipped_licensed_exclusion','skipped_empty_text','completed','failed') THEN
    RAISE EXCEPTION 'invalid_outcome';
  END IF;

  v_advance := p_outcome IN ('staged','skipped_licensed_exclusion','skipped_empty_text');

  INSERT INTO private.dawah_hadith_import_log(collection,source_number,outcome,source_url,detail)
  VALUES (p_collection,p_number,p_outcome,p_source_url,left(p_detail,500));

  UPDATE private.dawah_hadith_auto_import_control
     SET next_number = CASE WHEN v_advance THEN p_number + 1 ELSE p_number END,
         last_success_at = CASE WHEN v_advance THEN now() ELSE last_success_at END,
         completed_at = CASE WHEN p_outcome = 'completed' THEN now() ELSE completed_at END,
         next_run_at = date_trunc('hour', now())
           + ((floor(extract(minute FROM now()) / 15)::integer + 1) * interval '15 minutes'),
         last_error = CASE WHEN p_outcome = 'failed' THEN left(p_detail,500) ELSE NULL END,
         lock_token = NULL,
         locked_until = NULL,
         updated_at = now()
   WHERE collection = p_collection
     AND next_number = p_number
     AND lock_token = p_token;

  RETURN found;
END;
$function$;

-- Bring existing cursors back onto the same quarter-hour grid.
UPDATE private.dawah_hadith_auto_import_control
   SET next_run_at = date_trunc('hour', now())
       + ((floor(extract(minute FROM now()) / 15)::integer + 1) * interval '15 minutes'),
       updated_at = now()
 WHERE completed_at IS NULL
   AND (locked_until IS NULL OR locked_until < now());

-- Keep the Quran collector aligned too. Its cursor is currently complete, but the
-- same now()+15-minute drift would otherwise recur if Quran import is restarted.
CREATE OR REPLACE FUNCTION public.dawah_auto_import_finish(
  p_sura integer,
  p_token uuid,
  p_success boolean,
  p_error text DEFAULT NULL::text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  UPDATE public.dawah_auto_import_control
  SET next_sura = CASE WHEN p_success THEN p_sura + 1 ELSE next_sura END,
      completed_at = CASE WHEN p_success AND p_sura = 114 THEN now() ELSE completed_at END,
      last_success_at = CASE WHEN p_success THEN now() ELSE last_success_at END,
      last_error = CASE WHEN p_success THEN NULL ELSE left(coalesce(p_error,'unknown error'), 500) END,
      next_run_at = date_trunc('hour', now())
        + ((floor(extract(minute FROM now()) / 15)::integer + 1) * interval '15 minutes'),
      lock_token = NULL,
      locked_until = NULL,
      updated_at = now()
  WHERE id = 1 AND next_sura = p_sura AND lock_token = p_token;

  IF NOT found THEN
    RAISE EXCEPTION 'Import claim is no longer valid';
  END IF;
END;
$function$;
