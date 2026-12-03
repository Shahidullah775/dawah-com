CREATE OR REPLACE FUNCTION private.dawah_confirm_publish_core(p_queue_id uuid, p_slot_id text, p_facebook_post_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  q private.dawah_content_queue%rowtype;
  s public.autopost_slots%rowtype;
  v_run private.dawah_slot_runs%rowtype;
  v_now timestamptz := pg_catalog.now();
  v_comments text[];
  v_commentary text;
  v_tafhim_url text;
  v_ibn_kathir_url text;
  v_ref_parts text[];
  v_ayah_url text;
  v_enqueued jsonb;
  v_required integer;
  v_posted integer;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;
  IF p_facebook_post_id IS NULL OR pg_catalog.length(pg_catalog.btrim(p_facebook_post_id)) = 0 THEN
    RAISE EXCEPTION 'Facebook post ID is required';
  END IF;

  SELECT * INTO q
  FROM private.dawah_content_queue
  WHERE id = p_queue_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Queue item not found';
  END IF;

  IF q.status = 'published' AND q.external_post_id = p_facebook_post_id THEN
    RETURN pg_catalog.jsonb_build_object(
      'success', true, 'status', 'published', 'already_published', true, 'queue_id', q.id
    );
  END IF;
  IF q.status NOT IN ('approved', 'scheduled') THEN
    RAISE EXCEPTION 'Only approved or scheduled content can be published';
  END IF;
  IF q.external_post_id IS DISTINCT FROM p_facebook_post_id THEN
    RAISE EXCEPTION 'Facebook post ID has not been recorded for this queue item';
  END IF;

  SELECT * INTO s
  FROM public.autopost_slots
  WHERE id = p_slot_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Publishing slot not found';
  END IF;
  IF s.enabled IS NOT TRUE THEN
    RAISE EXCEPTION 'Publishing slot is disabled';
  END IF;
  IF q.source_name <> s.source_name OR q.sequence_no <> s.next_sequence THEN
    RAISE EXCEPTION 'Sequence mismatch: expected % for %, got %', s.next_sequence, s.source_name, q.sequence_no;
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.dawah_public_content
    WHERE source_name = q.source_name
      AND sequence_no = q.sequence_no
      AND is_published = true
  ) THEN
    RAISE EXCEPTION 'This sequence has already been published';
  END IF;

  SELECT * INTO v_run
  FROM private.dawah_slot_runs
  WHERE queue_id = p_queue_id
    AND slot_id = p_slot_id
    AND status IN ('post_recorded', 'published', 'needs_reconciliation')
  ORDER BY claimed_at DESC NULLS LAST
  LIMIT 1
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No recorded Facebook post run found for this queue item';
  END IF;
  IF v_run.facebook_post_id IS DISTINCT FROM p_facebook_post_id THEN
    RAISE EXCEPTION 'Facebook post ID does not match the recorded slot run';
  END IF;
  IF v_run.status = 'needs_reconciliation' OR v_run.evidence_ok IS FALSE THEN
    RETURN pg_catalog.jsonb_build_object(
      'success', false, 'status', 'needs_reconciliation',
      'queue_id', p_queue_id, 'slot_run_id', v_run.id,
      'reason', coalesce(v_run.last_reason, 'Publishing evidence requires reconciliation')
    );
  END IF;

  IF q.arabic_source_verified IS NOT TRUE OR nullif(pg_catalog.btrim(coalesce(q.arabic_source_evidence_url,'')), '') IS NULL THEN
    RAISE EXCEPTION 'Arabic source verification and evidence URL are required before publication';
  END IF;
  IF q.content_type='quran' AND (q.arabic_source_version IS DISTINCT FROM 'Uthmani 1.1' OR q.arabic_source_sha256 IS DISTINCT FROM 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af') THEN
    RAISE EXCEPTION 'Quran Arabic must use the pinned Tanzil Uthmani 1.1 source';
  END IF;

  IF q.content_type = 'quran' THEN
    IF nullif(pg_catalog.btrim(coalesce(q.arabic_text, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Quran Arabic text is required before publication';
    END IF;
    v_ref_parts := pg_catalog.regexp_match(
      pg_catalog.translate(q.reference_text, '০১২৩৪৫৬৭৮৯', '0123456789'),
      '([0-9]+)[^0-9]+([0-9]+)'
    );
    IF v_ref_parts IS NULL THEN
      RAISE EXCEPTION 'A verifiable Quran surah and ayah reference is required';
    END IF;
    v_ibn_kathir_url := 'https://quran.com/bn/' || v_ref_parts[1] || '%3A' || v_ref_parts[2] || '/tafsirs/bn-tafseer-ibn-e-kaseer';
    v_ayah_url := 'https://quran.com/' || v_ref_parts[1] || ':' || v_ref_parts[2];

    SELECT x INTO v_tafhim_url
    FROM unnest(coalesce(q.source_links, ARRAY[]::text[])) AS x
    WHERE x ILIKE '%tafheemulquranbangla.com%'
    LIMIT 1;
    v_tafhim_url := coalesce(v_tafhim_url, 'https://tafheemulquranbangla.com/tafheem-online/');

    v_comments := ARRAY[
      pg_catalog.concat_ws(E'\n\n', nullif(q.bismillah_text,''), q.arabic_text)
        || E'\n\nআরবি মূল পাঠ: Tanzil Project (Uthmani 1.1) — https://tanzil.net/'
        || E'\n\nআয়াতের তথ্য: ' || v_ayah_url,
      pg_catalog.concat_ws(E'\n\n',
        CASE WHEN nullif(q.footnotes,'') IS NOT NULL THEN 'পাদটীকা:' || E'\n' || q.footnotes ELSE NULL END,
        'বাংলা অনুবাদের উৎস: QuranEnc — ড. আবূ বকর মুহাম্মদ যাকারিয়া, সংস্করণ ১.১.১। https://quranenc.com/bn/home'),
      coalesce(nullif(q.tafhimul_quran, ''), 'তাফহীমুল কুরআনের আয়াতভিত্তিক ব্যাখ্যা পড়ুন:') || E'\n\nউৎস: ' || v_tafhim_url,
      coalesce(nullif(q.tafsir_ibn_kathir, ''), 'তাফসির ইবনে কাসিরের আয়াতভিত্তিক ব্যাখ্যা পড়ুন:') || E'\n\nউৎস: ' || v_ibn_kathir_url,
      E'PLEASE DO NOT REMOVE OR CHANGE THIS COPYRIGHT BLOCK\n\nTanzil Quran Text (Uthmani, Version 1.1)\nCopyright (C) 2007-2026 Tanzil Project\nLicense: Creative Commons Attribution 3.0\n\nThis copy of the Quran text is carefully produced, highly verified and continuously monitored by a group of specialists at Tanzil Project.\n\nTERMS OF USE:\n- Permission is granted to copy and distribute verbatim copies of this text, but CHANGING IT IS NOT ALLOWED.\n- This Quran text can be used in any website or application, provided that its source (Tanzil Project) is clearly indicated, and a link is made to tanzil.net to enable users to keep track of changes.\n- This copyright notice shall be included in all verbatim copies of the text, and shall be reproduced appropriately in all files derived from or containing substantial portion of this text.\n- Please check updates at: http://tanzil.net/updates/'
    ];
  ELSE
    IF q.source_rights_verified IS NOT TRUE OR nullif(pg_catalog.btrim(coalesce(q.rights_evidence_url, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Hadith source rights verification and evidence URL are required before publication';
    END IF;
    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one, '')), '') IS NULL
       OR nullif(pg_catalog.btrim(coalesce(q.explanation_two, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Both verified hadith source comments are required before publication';
    END IF;
    v_comments := ARRAY[q.explanation_one, q.explanation_two];
  END IF;

  v_required := coalesce(pg_catalog.array_length(v_comments, 1), 0);
  IF v_required < 1 OR EXISTS (
    SELECT 1 FROM unnest(v_comments) AS c
    WHERE nullif(pg_catalog.btrim(c), '') IS NULL
  ) THEN
    RAISE EXCEPTION 'Required comment text is missing';
  END IF;

  v_enqueued := private.dawah_enqueue_comment_jobs(q.id, p_facebook_post_id, v_comments);

  IF EXISTS (
    SELECT 1
    FROM private.dawah_comment_jobs j
    WHERE j.queue_id = p_queue_id
      AND j.status = 'posted'
      AND j.external_comment_id IS NOT NULL
      AND (
        (j.comment_number = 1 AND q.external_comment_one_id IS NOT NULL AND q.external_comment_one_id <> j.external_comment_id) OR
        (j.comment_number = 2 AND q.external_comment_two_id IS NOT NULL AND q.external_comment_two_id <> j.external_comment_id) OR
        (j.comment_number = 3 AND q.external_comment_three_id IS NOT NULL AND q.external_comment_three_id <> j.external_comment_id) OR
        (j.comment_number = 4 AND q.external_comment_four_id IS NOT NULL AND q.external_comment_four_id <> j.external_comment_id) OR
        (j.comment_number = 5 AND q.external_comment_five_id IS NOT NULL AND q.external_comment_five_id <> j.external_comment_id)
      )
  ) THEN
    UPDATE private.dawah_slot_runs
    SET status = 'needs_reconciliation',
        last_reason = 'A recorded Facebook comment ID conflicts with the comment-job record',
        updated_at = v_now
    WHERE id = v_run.id;
    INSERT INTO private.dawah_reconciliation_log (
      queue_id, slot_run_id, event, facebook_post_id, detail, actor
    ) VALUES (
      p_queue_id, v_run.id, 'comment_id_conflict', p_facebook_post_id,
      'A queue comment ID conflicts with the persisted comment-job ID', 'system'
    );
    RETURN pg_catalog.jsonb_build_object(
      'success', false, 'status', 'needs_reconciliation',
      'queue_id', p_queue_id, 'slot_run_id', v_run.id,
      'reason', 'A recorded Facebook comment ID conflicts with the comment-job record'
    );
  END IF;

  UPDATE private.dawah_content_queue q2
  SET external_comment_one_id = coalesce(q2.external_comment_one_id, (
        SELECT j.external_comment_id FROM private.dawah_comment_jobs j
        WHERE j.queue_id = p_queue_id AND j.comment_number = 1 AND j.status = 'posted'
      )),
      external_comment_two_id = coalesce(q2.external_comment_two_id, (
        SELECT j.external_comment_id FROM private.dawah_comment_jobs j
        WHERE j.queue_id = p_queue_id AND j.comment_number = 2 AND j.status = 'posted'
      )),
      external_comment_three_id = coalesce(q2.external_comment_three_id, (
        SELECT j.external_comment_id FROM private.dawah_comment_jobs j
        WHERE j.queue_id = p_queue_id AND j.comment_number = 3 AND j.status = 'posted'
      )),
      external_comment_four_id = coalesce(q2.external_comment_four_id, (
        SELECT j.external_comment_id FROM private.dawah_comment_jobs j
        WHERE j.queue_id = p_queue_id AND j.comment_number = 4 AND j.status = 'posted'
      )),
      external_comment_five_id = coalesce(q2.external_comment_five_id, (
        SELECT j.external_comment_id FROM private.dawah_comment_jobs j
        WHERE j.queue_id = p_queue_id AND j.comment_number = 5 AND j.status = 'posted'
      )),
      updated_at = v_now
  WHERE q2.id = p_queue_id;

  SELECT count(*) INTO v_posted
  FROM private.dawah_comment_jobs j
  WHERE j.queue_id = p_queue_id
    AND j.comment_number BETWEEN 1 AND v_required
    AND j.status = 'posted'
    AND nullif(pg_catalog.btrim(coalesce(j.external_comment_id, '')), '') IS NOT NULL;

  IF v_posted < v_required THEN
    UPDATE private.dawah_slot_runs
    SET status = 'post_recorded',
        facebook_post_id = p_facebook_post_id,
        post_recorded_at = coalesce(post_recorded_at, v_now),
        completed_at = NULL,
        updated_at = v_now
    WHERE id = v_run.id;

    RETURN pg_catalog.jsonb_build_object(
      'success', true,
      'status', 'comments_pending',
      'queue_id', p_queue_id,
      'slot_id', p_slot_id,
      'facebook_post_id', p_facebook_post_id,
      'required_comments', v_required,
      'posted_comments', v_posted,
      'queued_comments', coalesce((v_enqueued ->> 'queued')::integer, 0)
    );
  END IF;

  v_commentary := pg_catalog.concat_ws(E'\n\n', q.tafsir_ibn_kathir, q.tafhimul_quran, q.explanation_one, q.explanation_two);

  INSERT INTO public.dawah_public_content(
    content_type, source_name, sequence_no, arabic_text, bismillah_text, tanzil_arabic_text,
    arabic_source_sha256, arabic_source_version, bengali_translation,
    footnotes, translation_source, arabic_source, source_links,
    arabic_source_verified, arabic_source_evidence_url, source_rights_verified, rights_evidence_url,
    commentary, reference_text, card_text, is_published, published_at
  )
  VALUES (
    q.content_type, q.source_name, q.sequence_no, q.arabic_text, q.bismillah_text, q.tanzil_arabic_text,
    q.arabic_source_sha256, q.arabic_source_version, q.bengali_translation,
    q.footnotes, q.translation_source, q.arabic_source, q.source_links,
    q.arabic_source_verified, q.arabic_source_evidence_url, q.source_rights_verified, q.rights_evidence_url,
    v_commentary, q.reference_text, q.card_text, true, v_now
  )
  ON CONFLICT(source_name, sequence_no) DO UPDATE
    SET is_published = true, published_at = excluded.published_at
    WHERE public.dawah_public_content.is_published = false;

  UPDATE private.dawah_content_queue
  SET status = 'published',
      published_at = v_now,
      worker_claim_token = NULL,
      worker_claimed_at = NULL,
      updated_at = v_now
  WHERE id = p_queue_id;

  UPDATE public.autopost_slots
  SET next_sequence = next_sequence + 1, updated_at = v_now
  WHERE id = p_slot_id;

  INSERT INTO public.autopost_log(
    slot_id, sequence_no, reference, post_text, commentary,
    facebook_post_id, status, created_at
  )
  VALUES (
    p_slot_id, q.sequence_no, q.reference_text, q.card_text,
    v_commentary, p_facebook_post_id, 'success', v_now
  );

  UPDATE private.dawah_slot_runs
  SET status = 'published',
      facebook_post_id = p_facebook_post_id,
      completed_at = v_now,
      updated_at = v_now
  WHERE id = v_run.id;

  RETURN pg_catalog.jsonb_build_object(
    'success', true,
    'status', 'published',
    'queue_id', p_queue_id,
    'slot_id', p_slot_id,
    'sequence_no', q.sequence_no,
    'facebook_post_id', p_facebook_post_id,
    'required_comments', v_required,
    'posted_comments', v_posted
  );
END;
$function$;