-- Support source-preserving automatic photo cards for Quran and Hadith test posts.

CREATE OR REPLACE FUNCTION public.dawah_auto_card_pending(p_limit integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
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
      AND q0.arabic_source_verified IS TRUE
      AND nullif(pg_catalog.btrim(q0.arabic_source_evidence_url),'') IS NOT NULL
      AND (
        (
          q0.content_type='quran'
          AND q0.source_name='Quran'
          AND q0.sequence_no >= coalesce(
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
            (q0.source_name='Sahih al-Bukhari' AND q0.sequence_no >= coalesce(
              (SELECT s.next_sequence FROM public.autopost_slots s WHERE s.id='bukhari'),1
            ))
            OR
            (q0.source_name='Jami at-Tirmidhi' AND q0.sequence_no >= coalesce(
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

CREATE OR REPLACE FUNCTION public.dawah_auto_card_commit(p_content_id uuid, p_png_path text, p_jpg_path text, p_expected_hash text, p_gate jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_q private.dawah_content_queue%rowtype;
  v_card private.dawah_photocards%rowtype;
  v_png record;
  v_jpg record;
BEGIN
  SELECT * INTO v_q FROM private.dawah_content_queue WHERE id=p_content_id FOR UPDATE;
  IF NOT FOUND
     OR v_q.status NOT IN ('approved','pending_approval')
     OR v_q.content_type NOT IN ('quran','hadith')
     OR (v_q.content_type='quran' AND v_q.source_name<>'Quran')
     OR (v_q.content_type='hadith' AND v_q.source_name NOT IN ('Sahih al-Bukhari','Jami at-Tirmidhi'))
     OR v_q.arabic_source_verified IS NOT TRUE
     OR nullif(pg_catalog.btrim(v_q.arabic_source_evidence_url),'') IS NULL
     OR nullif(pg_catalog.btrim(v_q.translation_source),'') IS NULL
     OR nullif(pg_catalog.btrim(v_q.bengali_translation),'') IS NULL
     OR nullif(pg_catalog.btrim(v_q.reference_text),'') IS NULL
     OR (v_q.content_type='quran' AND (
        v_q.arabic_source_version IS DISTINCT FROM 'Uthmani 1.1'
        OR v_q.arabic_source_sha256 IS DISTINCT FROM 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af'
     ))
     OR (v_q.content_type='quran' AND nullif(pg_catalog.btrim(v_q.explanation_one),'') IS NULL)
     OR (v_q.content_type='hadith' AND (
        nullif(pg_catalog.btrim(v_q.explanation_one),'') IS NULL
        OR nullif(pg_catalog.btrim(v_q.explanation_two),'') IS NULL
     )) THEN
    RAISE EXCEPTION 'content is not source-verified or is missing its required secondary source comments' USING errcode='22023';
  END IF;

  IF private.dawah_card_content_hash(v_q) IS DISTINCT FROM p_expected_hash THEN
    RAISE EXCEPTION 'source changed during rendering' USING errcode='22023';
  END IF;

  IF coalesce(p_gate->>'ok','')<>'true'
     OR coalesce(p_gate->>'text_nonempty','')<>'true'
     OR coalesce(p_gate->>'ref_nonempty','')<>'true'
     OR coalesce(p_gate->>'text_exact','')<>'true'
     OR coalesce(p_gate->>'translation_preserved_verbatim','')<>'true'
     OR coalesce(p_gate->>'footnote_markers_preserved','')<>'true'
     OR coalesce(p_gate->>'bengali_font_loaded','')<>'true'
     OR coalesce(p_gate->>'source_link_included','')<>'true'
     OR coalesce(p_gate->>'no_truncation','')<>'true'
     OR coalesce((p_gate->>'bengali_font_px')::integer,0)<28
     OR coalesce((p_gate->>'bengali_lines')::integer,0)<1 THEN
    RAISE EXCEPTION 'verbatim card rendering quality gate did not pass' USING errcode='22023';
  END IF;

  IF p_png_path IS NULL OR p_jpg_path IS NULL
     OR p_png_path NOT LIKE 'cards/'||p_content_id::text||'/%.png'
     OR p_jpg_path NOT LIKE 'cards/'||p_content_id::text||'/%.jpg'
     OR p_png_path LIKE '%..%' OR p_jpg_path LIKE '%..%' THEN
    RAISE EXCEPTION 'invalid export paths' USING errcode='22023';
  END IF;

  SELECT o.name,(o.metadata->>'size')::bigint AS object_size,o.metadata->>'mimetype' AS mime
    INTO v_png FROM storage.objects o
    WHERE o.bucket_id='dawah-cards' AND o.name=p_png_path LIMIT 1;
  IF NOT FOUND OR coalesce(v_png.object_size,0)<=0 OR v_png.mime<>'image/png' THEN
    RAISE EXCEPTION 'PNG export missing or invalid in storage' USING errcode='22023';
  END IF;

  SELECT o.name,(o.metadata->>'size')::bigint AS object_size,o.metadata->>'mimetype' AS mime
    INTO v_jpg FROM storage.objects o
    WHERE o.bucket_id='dawah-cards' AND o.name=p_jpg_path LIMIT 1;
  IF NOT FOUND OR coalesce(v_jpg.object_size,0)<=0 OR v_jpg.mime<>'image/jpeg' THEN
    RAISE EXCEPTION 'JPEG export missing or invalid in storage' USING errcode='22023';
  END IF;

  SELECT * INTO v_card FROM private.dawah_photocards
  WHERE content_id=p_content_id
    AND content_hash=p_expected_hash
    AND status IN ('approved','scheduled','published')
  ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
  IF FOUND THEN
    RETURN pg_catalog.jsonb_build_object('card_id',v_card.id,'already_committed',true);
  END IF;

  INSERT INTO private.dawah_photocards(
    content_id,status,template,size_key,layout,png_path,jpg_path,content_hash,
    approved_by,approved_at,approval_method,attempts
  ) VALUES (
    p_content_id,'approved','auto-verbatim-source','square',
    pg_catalog.jsonb_build_object(
      'auto',true,'approval_method','automated_gate','gate',p_gate,
      'translation_preserved_verbatim',true,'content_type',v_q.content_type
    ),
    p_png_path,p_jpg_path,private.dawah_card_content_hash(v_q),
    NULL,pg_catalog.now(),'automated_gate',0
  ) RETURNING * INTO v_card;

  INSERT INTO private.dawah_moderator_activity(actor_user_id,content_id,action,details)
  VALUES (NULL,p_content_id,'approve',
    pg_catalog.jsonb_build_object(
      'area','photocard','card_id',v_card.id,'auto',true,
      'approval_method','automated_gate','gate',p_gate
    ));

  UPDATE private.dawah_content_queue
     SET status='approved',
         reviewed_at=coalesce(reviewed_at,pg_catalog.now()),
         review_method=coalesce(review_method,'automated_source_verified'),
         updated_at=pg_catalog.now()
   WHERE id=p_content_id AND status='pending_approval';

  RETURN pg_catalog.jsonb_build_object('card_id',v_card.id,'approval_method','automated_gate');
END;
$function$;