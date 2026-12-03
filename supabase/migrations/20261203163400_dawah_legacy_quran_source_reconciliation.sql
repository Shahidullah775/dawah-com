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
WHERE q.content_type = 'quran'
  AND q.sequence_no BETWEEN 1 AND 3
  AND q.arabic_source_evidence_url IS NULL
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
WHERE p.content_type = 'quran'
  AND p.is_published = TRUE
  AND p.sequence_no IN (1, 2)
  AND p.arabic_source_verified IS NOT TRUE
  AND t.sura_number = 1
  AND t.aya_number = p.sequence_no
  AND t.source_version = 'Uthmani 1.1'
  AND t.source_sha256 = 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af';
