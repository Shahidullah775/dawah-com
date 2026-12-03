CREATE OR REPLACE FUNCTION public.dawah_tanzil_get_sura(p_sura integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF coalesce(auth.jwt()->>'role','') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required' USING errcode='42501';
  END IF;
  IF p_sura IS NULL OR p_sura < 1 OR p_sura > 114 THEN
    RAISE EXCEPTION 'invalid surah number' USING errcode='22023';
  END IF;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'sura_number',r.sura_number,
      'aya_number',r.aya_number,
      'arabic_text',r.verse_text,
      'bismillah_text',r.bismillah_text,
      'tanzil_arabic_text',r.arabic_text,
      'arabic_source_verified',true,
      'arabic_source_evidence_url','https://tanzil.net/#'||r.sura_number::text||':'||r.aya_number::text,
      'arabic_source_sha256',r.source_sha256,
      'arabic_source_version',r.source_version
    ) ORDER BY r.aya_number)
    FROM private.dawah_tanzil_reference r
    WHERE r.sura_number=p_sura
  ),'[]'::jsonb);
END;
$function$;

REVOKE ALL ON FUNCTION public.dawah_tanzil_get_sura(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.dawah_tanzil_get_sura(integer) TO service_role;
