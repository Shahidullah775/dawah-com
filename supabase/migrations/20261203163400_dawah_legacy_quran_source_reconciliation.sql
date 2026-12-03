-- Reconcile the three legacy Al-Fatiha queue items and two published rows
-- with the pinned Tanzil Uthmani 1.1 text. Bengali translation and footnotes
-- are deliberately untouched. This is a no-op on a fresh database.

UPDATE private.dawah_content_queue q
SET arabic_text = t.verse_text,
    bismillah_text = t.bismillah_text,
    tanzil_arabic_text = t.arabic_text,
    arabic_source = 'Tanzil Quran Text (Uthmani, Version 1.1)',
    arabic_source_verified = TRUE,
    arabic_source_version = t.source_version,
    arabic_source_sha256 = t.source_sha256,
    arabic_source_evidence_url = 'https://tanzil.net/#' || t.sura_number::text || ':' || t.aya_number::text,
    updated_at = pg_catalog.now()
FROM private.dawah_tanzil_reference t
WHERE q.id IN (
    '7c416d16-e1f4-4f98-a80e-655376ee6933'::uuid,
    'bc3314f2-c925-4d47-b771-600fc0aef77b'::uuid,
    '8d6cc66e-f1ec-487f-972a-6e6160fa5716'::uuid
  )
  AND t.sura_number = 1
  AND t.aya_number = q.sequence_no
  AND t.source_version = 'Uthmani 1.1'
  AND t.source_sha256 = 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af';

UPDATE public.dawah_public_content p
SET arabic_text = t.verse_text,
    bismillah_text = t.bismillah_text,
    tanzil_arabic_text = t.arabic_text,
    arabic_source = 'Tanzil Quran Text (Uthmani, Version 1.1)',
    arabic_source_verified = TRUE,
    arabic_source_version = t.source_version,
    arabic_source_sha256 = t.source_sha256,
    arabic_source_evidence_url = 'https://tanzil.net/#' || t.sura_number::text || ':' || t.aya_number::text,
    source_links = array_append(
      array_remove(coalesce(p.source_links, ARRAY[]::text[]), 'https://tanzil.net/download/'),
      'https://tanzil.net/#' || t.sura_number::text || ':' || t.aya_number::text
    )
FROM private.dawah_tanzil_reference t
WHERE p.id IN (
    '493e974d-1106-46d6-b586-11d90c6b6690'::uuid,
    'c81ab25d-73bd-43d7-a2e3-1549030f941f'::uuid
  )
  AND t.sura_number = 1
  AND t.aya_number = p.sequence_no
  AND t.source_version = 'Uthmani 1.1'
  AND t.source_sha256 = 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af';
