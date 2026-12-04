-- Record source-specific republication evidence for exact, attributed content.
-- QuranEnc: Bengali Zakaria v1.1.1 terms permit verbatim republication with source, translator and version attribution.
-- HadithBD: its copyright notice permits copy/paste for dawah use including Facebook/YouTube/blogs/articles; source is cited.
-- Exclude the legacy sequence-3 text-only post because its actual caption/version attribution is not independently verified.
UPDATE private.dawah_content_queue q
SET source_rights_verified = true,
    rights_evidence_url = CASE
      WHEN q.content_type='quran' THEN 'https://quranenc.com/en/browse/bengali_zakaria'
      WHEN q.content_type='hadith' THEN 'https://www.hadithbd.com/'
    END,
    updated_at = pg_catalog.now()
WHERE (
    q.content_type='quran'
    AND q.translation_source ILIKE '%QuranEnc%'
    AND q.translation_source ILIKE '%1.1.1%'
    AND q.source_links::text ILIKE '%quranenc.com%'
    AND q.id <> '8d6cc66e-f1ec-487f-972a-6e6160fa5716'
  )
  OR (
    q.content_type='hadith'
    AND q.translation_source ILIKE '%HadithBD%'
    AND q.source_links::text ILIKE '%hadithbd.com%'
  );

UPDATE public.dawah_public_content p
SET source_rights_verified = true,
    rights_evidence_url = CASE
      WHEN p.content_type='quran' THEN 'https://quranenc.com/en/browse/bengali_zakaria'
      WHEN p.content_type='hadith' THEN 'https://www.hadithbd.com/'
    END
WHERE (
    p.content_type='quran'
    AND p.translation_source ILIKE '%QuranEnc%'
    AND p.translation_source ILIKE '%1.1.1%'
    AND p.source_links::text ILIKE '%quranenc.com%'
  )
  OR (
    p.content_type='hadith'
    AND p.translation_source ILIKE '%HadithBD%'
    AND p.source_links::text ILIKE '%hadithbd.com%'
  );
