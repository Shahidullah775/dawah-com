ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS source_arabic_text text;
ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS tanzil_arabic_text text;
ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS bismillah_text text;
ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS arabic_source_verified boolean NOT NULL DEFAULT false;
ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS arabic_source_evidence_url text;
ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS arabic_source_sha256 text;
ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS arabic_source_version text;

ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS source_arabic_text text;
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS tanzil_arabic_text text;
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS bismillah_text text;
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS arabic_source_sha256 text;
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS arabic_source_version text;

ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS bismillah_text text;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS tanzil_arabic_text text;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS arabic_source_sha256 text;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS arabic_source_version text;

UPDATE public.dawah_source_staging s
SET source_arabic_text = coalesce(s.source_arabic_text,s.arabic_text),
    tanzil_arabic_text = r.arabic_text,
    bismillah_text = r.bismillah_text,
    arabic_text = r.verse_text,
    arabic_source = 'Tanzil Quran Text (Uthmani 1.1; CC BY 3.0), verbatim source; Bismillah segmented separately',
    arabic_source_verified = true,
    arabic_source_evidence_url = 'https://tanzil.net/#' || s.sura_number::text || ':' || s.aya_number::text,
    arabic_source_sha256 = r.source_sha256,
    arabic_source_version = r.source_version
FROM private.dawah_tanzil_reference r
WHERE s.content_type='quran'
  AND s.sura_number=r.sura_number
  AND s.aya_number=r.aya_number;

UPDATE private.dawah_content_queue q
SET source_arabic_text = coalesce(q.source_arabic_text,q.arabic_text),
    tanzil_arabic_text = r.arabic_text,
    bismillah_text = r.bismillah_text,
    arabic_text = r.verse_text,
    arabic_source = 'Tanzil Quran Text (Uthmani 1.1; CC BY 3.0), verbatim source; Bismillah segmented separately',
    arabic_source_verified = true,
    arabic_source_evidence_url = 'https://tanzil.net/#' || s.sura_number::text || ':' || s.aya_number::text,
    arabic_source_sha256 = r.source_sha256,
    arabic_source_version = r.source_version,
    source_links = ARRAY(
      SELECT DISTINCT x
      FROM unnest(coalesce(q.source_links,ARRAY[]::text[]) ||
        ARRAY['https://tanzil.net/','https://tanzil.net/#' || s.sura_number::text || ':' || s.aya_number::text]) AS u(x)
      WHERE x IS NOT NULL
      ORDER BY x
    ),
    updated_at = now()
FROM public.dawah_source_staging s
JOIN private.dawah_tanzil_reference r
  ON r.sura_number=s.sura_number AND r.aya_number=s.aya_number
WHERE q.content_type='quran'
  AND q.status='pending_approval'
  AND q.external_post_id IS NULL
  AND s.content_type='quran'
  AND s.raw_source->>'id'=q.sequence_no::text;

DO $verify$
DECLARE v_stage integer; v_queue integer; v_stage_verified integer; v_queue_verified integer;
BEGIN
  SELECT count(*),count(*) FILTER (WHERE arabic_source_verified IS TRUE AND arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af')
  INTO v_stage,v_stage_verified FROM public.dawah_source_staging WHERE content_type='quran';
  SELECT count(*),count(*) FILTER (WHERE arabic_source_verified IS TRUE AND arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af')
  INTO v_queue,v_queue_verified FROM private.dawah_content_queue
  WHERE content_type='quran' AND status='pending_approval' AND external_post_id IS NULL;
  IF v_stage<>6236 OR v_stage_verified<>6236 OR v_queue<>6233 OR v_queue_verified<>6233 THEN
    RAISE EXCEPTION 'Tanzil propagation failed: staging %/%; pending queue %/%',v_stage_verified,v_stage,v_queue_verified,v_queue;
  END IF;
END;
$verify$;
