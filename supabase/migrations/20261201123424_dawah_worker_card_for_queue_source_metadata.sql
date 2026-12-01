CREATE OR REPLACE FUNCTION public.dawah_worker_card_for_queue(p_queue_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  select coalesce((
    select pg_catalog.jsonb_build_object(
      'card_id', c.id, 'png_path', c.png_path, 'jpg_path', c.jpg_path,
      'size_key', c.size_key, 'approved_at', c.approved_at,
      'bengali', q.bengali_translation, 'reference', q.reference_text,
      'footnotes', q.footnotes, 'translation_source', q.translation_source,
      'source_links', q.source_links,
      'bismillah', q.bismillah_text, 'arabic_source', q.arabic_source,
      'arabic_source_verified', q.arabic_source_verified,
      'arabic_source_evidence_url', q.arabic_source_evidence_url,
      'arabic_source_version', q.arabic_source_version,
      'arabic_source_sha256', q.arabic_source_sha256
    )
    from private.dawah_photocards c
    join private.dawah_content_queue q on q.id = c.content_id
    where c.content_id = p_queue_id
      and c.status = 'approved'
      and c.png_path is not null
      and c.content_hash = private.dawah_card_content_hash(q)
      and q.arabic_source_verified IS TRUE
      and q.arabic_source_version='Uthmani 1.1'
      and q.arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af'
    order by c.approved_at desc nulls last
    limit 1
  ), '{}'::jsonb);
$function$;