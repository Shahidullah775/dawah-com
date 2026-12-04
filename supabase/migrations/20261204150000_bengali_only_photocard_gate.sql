-- The user's card design is Bengali-only. Replace the legacy source-link-on-card gate
-- with an explicit assertion that the rendered card contains Bengali text only.
DO $migration$
DECLARE
  v_definition text;
  v_old text := $old$OR coalesce(p_gate->>'source_link_included','')<>'true'$old$;
  v_new text := $new$OR coalesce(p_gate->>'card_contains_only_bengali','')<>'true'$new$;
BEGIN
  SELECT pg_catalog.pg_get_functiondef(
    'public.dawah_auto_card_commit(uuid,text,text,text,jsonb)'::pg_catalog.regprocedure
  ) INTO v_definition;

  IF pg_catalog.strpos(v_definition, v_old) = 0 THEN
    RAISE EXCEPTION 'Expected legacy source-link card gate was not found; refusing an unsafe function rewrite';
  END IF;

  v_definition := pg_catalog.replace(v_definition, v_old, v_new);
  EXECUTE v_definition;
END
$migration$;
