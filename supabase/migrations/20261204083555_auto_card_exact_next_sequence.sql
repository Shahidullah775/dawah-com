-- Do not render cards ahead of the next sequence for any publishing slot.
-- This prevents a blocked earlier item from causing future cards to be prepared out of order.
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
          AND q0.sequence_no = coalesce(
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
            (q0.source_name='Sahih al-Bukhari' AND q0.sequence_no = coalesce(
              (SELECT s.next_sequence FROM public.autopost_slots s WHERE s.id='bukhari'),1
            ))
            OR
            (q0.source_name='Jami at-Tirmidhi' AND q0.sequence_no = coalesce(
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
