-- Preserve upstream file/edition identifiers while assigning a contiguous per-collection
-- publication sequence. This supports multiple hadith variants in one source JSON file.
ALTER TABLE public.dawah_hadith_source_staging
  ADD COLUMN IF NOT EXISTS sequence_no integer;

WITH numbered AS (
  SELECT id,
         row_number() OVER (
           PARTITION BY collection
           ORDER BY source_number, source_edition_number::numeric, id
         )::integer AS sequence_no
  FROM public.dawah_hadith_source_staging
)
UPDATE public.dawah_hadith_source_staging AS target
SET sequence_no = numbered.sequence_no
FROM numbered
WHERE target.id = numbered.id
  AND target.sequence_no IS NULL;

ALTER TABLE public.dawah_hadith_source_staging
  ALTER COLUMN sequence_no SET NOT NULL,
  ALTER COLUMN source_edition_number SET NOT NULL;

ALTER TABLE public.dawah_hadith_source_staging
  DROP CONSTRAINT IF EXISTS dawah_hadith_source_staging_collection_source_number_api_ve_key;

ALTER TABLE public.dawah_hadith_source_staging
  ADD CONSTRAINT dawah_hadith_source_staging_source_variant_key
  UNIQUE (collection, source_number, source_edition_number, api_version);

ALTER TABLE public.dawah_hadith_source_staging
  ADD CONSTRAINT dawah_hadith_source_staging_collection_sequence_key
  UNIQUE (collection, sequence_no);
