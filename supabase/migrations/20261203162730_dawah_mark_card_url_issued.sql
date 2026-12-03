CREATE OR REPLACE FUNCTION private.dawah_mark_card_url_issued(
  p_queue_id uuid,
  p_claim_token uuid,
  p_card_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;

  UPDATE private.dawah_slot_runs r
  SET card_url_issued_at = coalesce(r.card_url_issued_at, pg_catalog.now()),
      updated_at = pg_catalog.now()
  WHERE r.queue_id = p_queue_id
    AND r.claim_token = p_claim_token
    AND r.card_id = p_card_id
    AND r.status = 'claimed'
    AND EXISTS (
      SELECT 1
      FROM private.dawah_content_queue q
      WHERE q.id = p_queue_id
        AND q.worker_claim_token = p_claim_token
        AND q.status IN ('approved', 'scheduled')
    );

  RETURN FOUND;
END;
$function$;

CREATE OR REPLACE FUNCTION public.dawah_worker_mark_card_url_issued(
  p_queue_id uuid,
  p_claim_token uuid,
  p_card_id uuid
)
RETURNS boolean
LANGUAGE sql
SET search_path TO ''
AS $function$
  SELECT private.dawah_mark_card_url_issued(p_queue_id, p_claim_token, p_card_id);
$function$;

REVOKE ALL ON FUNCTION private.dawah_mark_card_url_issued(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.dawah_mark_card_url_issued(uuid, uuid, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.dawah_worker_mark_card_url_issued(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dawah_worker_mark_card_url_issued(uuid, uuid, uuid) TO service_role;
