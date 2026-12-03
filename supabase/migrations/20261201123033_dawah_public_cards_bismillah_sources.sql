CREATE OR REPLACE FUNCTION public.dawah_public_cards(p_limit integer DEFAULT 24)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(x) order by x.website_published_at desc), '[]'::jsonb)
  from (
    select c.id, c.size_key, c.png_path, c.jpg_path, c.website_published_at,
           q.content_type, q.source_name, q.sequence_no, q.reference_text,
           q.arabic_text, q.bismillah_text, q.bengali_translation, q.footnotes,
           q.translation_source, q.arabic_source, q.arabic_source_verified,
           q.arabic_source_evidence_url, q.source_links
    from private.dawah_photocards c
    join private.dawah_content_queue q on q.id = c.content_id
    where c.status = 'approved' and c.website_published_at is not null
      and c.content_hash = private.dawah_card_content_hash(q)
    order by c.website_published_at desc
    limit least(greatest(coalesce(p_limit, 24), 1), 60)
  ) x;
$function$;