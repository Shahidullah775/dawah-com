-- Owner decision 2026-12-04 (option "fully automatic"): Quran text comes from one pinned, SHA-verified source
-- (Tanzil Uthmani 1.1 for Arabic, QuranEnc for Bengali), so items need no per-item human review. An item becomes
-- publishable ONLY when an automated card passes every rendering/source gate: the queue row is flipped to
-- 'approved' inside dawah_auto_card_commit, never before. The review is recorded honestly as
-- review_method='automated_source_verified' (reviewed_by stays NULL; it is never attributed to a person).
-- Wrong posts can be deleted on Facebook (owner's stated rollback). Hadith stay blocked (rights not verified).
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS review_method text;
ALTER TABLE private.dawah_content_queue DROP CONSTRAINT IF EXISTS dawah_content_queue_review_method_check;
ALTER TABLE private.dawah_content_queue ADD CONSTRAINT dawah_content_queue_review_method_check
  CHECK (review_method IS NULL OR review_method IN ('human','automated_source_verified'));
UPDATE private.dawah_content_queue SET review_method='human' WHERE reviewed_by IS NOT NULL AND review_method IS NULL;

DO $patch$
DECLARE
  d text; d2 text;
BEGIN
  -- 1. claim: accept automated review
  d := pg_get_functiondef('private.dawah_claim_next_content(text)'::regprocedure);
  d2 := replace(d, E'    and q.reviewed_by is not null\n    and q.reviewed_at is not null\n',
                   E'    and q.reviewed_at is not null\n    and (q.reviewed_by is not null or q.review_method = ''automated_source_verified'')\n');
  IF d2 = d THEN RAISE EXCEPTION 'claim patch did not apply'; END IF;
  EXECUTE d2;

  -- 2. pending: include pending_approval items from the current publishing sequence onward
  d := pg_get_functiondef('public.dawah_auto_card_pending(integer)'::regprocedure);
  d2 := replace(d, E'WHERE q0.status = ''approved''', E'WHERE q0.status IN (''pending_approval'',''approved'')');
  IF d2 = d THEN RAISE EXCEPTION 'pending patch 1 did not apply'; END IF;
  d := d2;
  d2 := replace(d, E'      AND q0.reviewed_by IS NOT NULL\n      AND q0.reviewed_at IS NOT NULL\n',
                   E'      AND q0.sequence_no >= coalesce((SELECT s.next_sequence FROM public.autopost_slots s WHERE s.id = ''quran_stream''), 1)\n');
  IF d2 = d THEN RAISE EXCEPTION 'pending patch 2 did not apply'; END IF;
  EXECUTE d2;

  -- 3. commit: no per-item human review; approve the queue row only together with a gate-passed card
  d := pg_get_functiondef('public.dawah_auto_card_commit(uuid,text,text,text,jsonb)'::regprocedure);
  d2 := replace(d, E'v_q.status <> ''approved''', E'v_q.status NOT IN (''approved'',''pending_approval'')');
  IF d2 = d THEN RAISE EXCEPTION 'commit patch 1 did not apply'; END IF;
  d := d2;
  d2 := replace(d, E'     OR v_q.reviewed_by IS NULL OR v_q.reviewed_at IS NULL\n', '');
  IF d2 = d THEN RAISE EXCEPTION 'commit patch 2 did not apply'; END IF;
  d := d2;
  d2 := replace(d, E'  RETURN pg_catalog.jsonb_build_object(''card_id'',v_card.id,''approval_method'',''automated_gate'');',
    E'  UPDATE private.dawah_content_queue\n     SET status = ''approved'', reviewed_at = coalesce(reviewed_at, pg_catalog.now()),\n         review_method = coalesce(review_method, ''automated_source_verified''), updated_at = pg_catalog.now()\n   WHERE id = p_content_id AND status = ''pending_approval'';\n\n  RETURN pg_catalog.jsonb_build_object(''card_id'',v_card.id,''approval_method'',''automated_gate'');');
  IF d2 = d THEN RAISE EXCEPTION 'commit patch 3 did not apply'; END IF;
  EXECUTE d2;
END
$patch$;

REVOKE ALL ON FUNCTION public.dawah_auto_card_pending(integer) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dawah_auto_card_pending(integer) TO service_role;
REVOKE ALL ON FUNCTION public.dawah_auto_card_commit(uuid, text, text, text, jsonb) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dawah_auto_card_commit(uuid, text, text, text, jsonb) TO service_role;
