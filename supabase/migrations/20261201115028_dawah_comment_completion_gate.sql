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
      q.arabic_text || E'\n\nআরবি মূল পাঠ ও আয়াতের পাতা: ' || v_ayah_url,
      coalesce(nullif(q.tafhimul_quran, ''), 'তাফহীমুল কুরআনের আয়াতভিত্তিক ব্যাখ্যা পড়ুন:') || E'\n\nউৎস: ' || v_tafhim_url,
      coalesce(nullif(q.tafsir_ibn_kathir, ''), 'তাফসির ইবনে কাসিরের আয়াতভিত্তিক ব্যাখ্যা পড়ুন:') || E'\n\nউৎস: ' || v_ibn_kathir_url,
      'বাংলা অনুবাদের উৎস: QuranEnc — ড. আবূ বকর মুহাম্মদ যাকারিয়া, সংস্করণ ১.১.১। https://quranenc.com/bn/home',
      'আরও তাফসির ও আয়াতভিত্তিক তথ্য: https://quran.com/bn/tafsirs'
    ];
  ELSE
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
    content_type, source_name, sequence_no, arabic_text, bengali_translation,
    commentary, reference_text, card_text, is_published, published_at
  )
  VALUES (
    q.content_type, q.source_name, q.sequence_no, q.arabic_text, q.bengali_translation,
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

CREATE OR REPLACE FUNCTION private.dawah_finish_comment_job(p_job_id uuid, p_comment_id text, p_error text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  j private.dawah_comment_jobs%rowtype;
  q private.dawah_content_queue%rowtype;
  v_run private.dawah_slot_runs%rowtype;
  v_required integer;
  v_posted integer;
  v_result jsonb;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;

  SELECT * INTO j
  FROM private.dawah_comment_jobs
  WHERE id = p_job_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF p_error IS NOT NULL THEN
    IF j.status = 'posted' AND j.external_comment_id IS NOT NULL THEN
      RETURN true;
    END IF;
    UPDATE private.dawah_comment_jobs
    SET status = CASE WHEN attempts >= 5 THEN 'failed' ELSE 'pending' END,
        last_error = p_error,
        locked_until = NULL,
        due_at = CASE WHEN attempts >= 5 THEN due_at ELSE pg_catalog.now() + interval '10 minutes' END,
        updated_at = pg_catalog.now()
    WHERE id = p_job_id
      AND status = 'processing';
    RETURN FOUND;
  END IF;

  IF p_comment_id IS NULL OR pg_catalog.btrim(p_comment_id) = '' THEN
    RAISE EXCEPTION 'Facebook comment ID is required';
  END IF;

  IF j.status = 'posted' THEN
    IF j.external_comment_id IS DISTINCT FROM p_comment_id THEN
      SELECT * INTO v_run
      FROM private.dawah_slot_runs
      WHERE queue_id = j.queue_id AND status = 'post_recorded'
      ORDER BY claimed_at DESC NULLS LAST
      LIMIT 1
      FOR UPDATE;
      IF FOUND THEN
        UPDATE private.dawah_slot_runs
        SET status = 'needs_reconciliation',
            last_reason = 'The same comment job returned a different Facebook comment ID',
            updated_at = pg_catalog.now()
        WHERE id = v_run.id;
        INSERT INTO private.dawah_reconciliation_log(
          queue_id, slot_run_id, event, facebook_post_id, detail, actor
        ) VALUES (
          j.queue_id, v_run.id, 'comment_id_conflict', v_run.facebook_post_id,
          'The same comment job returned a different Facebook comment ID', 'system'
        );
      END IF;
      RETURN false;
    END IF;
  ELSE
    UPDATE private.dawah_comment_jobs
    SET status = 'posted',
        external_comment_id = p_comment_id,
        last_error = NULL,
        locked_until = NULL,
        updated_at = pg_catalog.now()
    WHERE id = p_job_id
      AND status = 'processing'
      AND (external_comment_id IS NULL OR external_comment_id = p_comment_id)
    RETURNING * INTO j;
    IF NOT FOUND THEN
      RETURN false;
    END IF;
  END IF;

  SELECT * INTO q
  FROM private.dawah_content_queue
  WHERE id = j.queue_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF (j.comment_number = 1 AND q.external_comment_one_id IS NOT NULL AND q.external_comment_one_id <> p_comment_id)
     OR (j.comment_number = 2 AND q.external_comment_two_id IS NOT NULL AND q.external_comment_two_id <> p_comment_id)
     OR (j.comment_number = 3 AND q.external_comment_three_id IS NOT NULL AND q.external_comment_three_id <> p_comment_id)
     OR (j.comment_number = 4 AND q.external_comment_four_id IS NOT NULL AND q.external_comment_four_id <> p_comment_id)
     OR (j.comment_number = 5 AND q.external_comment_five_id IS NOT NULL AND q.external_comment_five_id <> p_comment_id) THEN
    SELECT * INTO v_run
    FROM private.dawah_slot_runs
    WHERE queue_id = j.queue_id AND status = 'post_recorded'
    ORDER BY claimed_at DESC NULLS LAST
    LIMIT 1
    FOR UPDATE;
    IF FOUND THEN
      UPDATE private.dawah_slot_runs
      SET status = 'needs_reconciliation',
          last_reason = 'A queue comment ID conflicts with the persisted comment-job ID',
          updated_at = pg_catalog.now()
      WHERE id = v_run.id;
      INSERT INTO private.dawah_reconciliation_log(
        queue_id, slot_run_id, event, facebook_post_id, detail, actor
      ) VALUES (
        j.queue_id, v_run.id, 'comment_id_conflict', v_run.facebook_post_id,
        'A queue comment ID conflicts with the persisted comment-job ID', 'system'
      );
    END IF;
    RETURN false;
  END IF;

  UPDATE private.dawah_content_queue
  SET external_comment_one_id = CASE WHEN j.comment_number = 1 THEN p_comment_id ELSE external_comment_one_id END,
      external_comment_two_id = CASE WHEN j.comment_number = 2 THEN p_comment_id ELSE external_comment_two_id END,
      external_comment_three_id = CASE WHEN j.comment_number = 3 THEN p_comment_id ELSE external_comment_three_id END,
      external_comment_four_id = CASE WHEN j.comment_number = 4 THEN p_comment_id ELSE external_comment_four_id END,
      external_comment_five_id = CASE WHEN j.comment_number = 5 THEN p_comment_id ELSE external_comment_five_id END,
      updated_at = pg_catalog.now()
  WHERE id = j.queue_id;

  v_required := CASE WHEN q.content_type = 'quran' THEN 5 ELSE 2 END;
  SELECT count(*) INTO v_posted
  FROM private.dawah_comment_jobs
  WHERE queue_id = j.queue_id
    AND comment_number BETWEEN 1 AND v_required
    AND status = 'posted'
    AND nullif(pg_catalog.btrim(coalesce(external_comment_id, '')), '') IS NOT NULL;

  IF v_posted >= v_required THEN
    SELECT * INTO v_run
    FROM private.dawah_slot_runs
    WHERE queue_id = j.queue_id AND status = 'post_recorded'
    ORDER BY claimed_at DESC NULLS LAST
    LIMIT 1
    FOR UPDATE;

    IF FOUND THEN
      BEGIN
        v_result := private.dawah_confirm_publish_core(j.queue_id, v_run.slot_id, v_run.facebook_post_id);
      EXCEPTION WHEN OTHERS THEN
        UPDATE private.dawah_slot_runs
        SET status = 'needs_reconciliation',
            last_reason = 'All comments were recorded, but final publication confirmation failed: ' || SQLERRM,
            updated_at = pg_catalog.now()
        WHERE id = v_run.id;
        INSERT INTO private.dawah_reconciliation_log(
          queue_id, slot_run_id, event, facebook_post_id, detail, actor
        ) VALUES (
          j.queue_id, v_run.id, 'comment_completion_finalize_error', v_run.facebook_post_id,
          SQLERRM, 'system'
        );
      END;
    END IF;
  END IF;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION private.dawah_claim_comment_job()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  j record;
  tok uuid := pg_catalog.gen_random_uuid();
  v_recovered boolean;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM private.dawah_settings WHERE automation_enabled = true
  ) THEN
    RETURN pg_catalog.jsonb_build_object('status', 'paused');
  END IF;

  SELECT * INTO j
  FROM private.dawah_comment_jobs
  WHERE (status = 'pending' AND due_at <= pg_catalog.now())
     OR (status = 'processing' AND locked_until < pg_catalog.now())
  ORDER BY due_at, id
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status', 'empty');
  END IF;

  IF nullif(pg_catalog.btrim(coalesce(j.external_comment_id, '')), '') IS NOT NULL THEN
    UPDATE private.dawah_comment_jobs
    SET status = 'processing',
        locked_until = pg_catalog.now() + interval '10 minutes',
        updated_at = pg_catalog.now()
    WHERE id = j.id
      AND status IN ('pending', 'processing');

    v_recovered := private.dawah_finish_comment_job(j.id, j.external_comment_id, NULL);
    RETURN pg_catalog.jsonb_build_object(
      'status', CASE WHEN v_recovered THEN 'already_posted' ELSE 'needs_reconciliation' END,
      'job_id', j.id,
      'external_comment_id', j.external_comment_id
    );
  END IF;

  UPDATE private.dawah_comment_jobs
  SET status = 'processing',
      attempts = attempts + 1,
      locked_until = pg_catalog.now() + interval '10 minutes',
      updated_at = pg_catalog.now()
  WHERE id = j.id;

  RETURN pg_catalog.jsonb_build_object(
    'status', 'claimed',
    'job_id', j.id,
    'queue_id', j.queue_id,
    'facebook_post_id', j.facebook_post_id,
    'comment_number', j.comment_number,
    'comment_text', j.comment_text,
    'attempts', j.attempts + 1
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.dawah_confirm_publish(p_queue_id uuid, p_slot_id text, p_facebook_post_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  q private.dawah_content_queue%rowtype;
  v_run private.dawah_slot_runs%rowtype;
  v_val jsonb;
  v_ok boolean;
  v_result jsonb;
  v_reason text;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;

  SELECT * INTO q
  FROM private.dawah_content_queue
  WHERE id = p_queue_id;
  IF FOUND AND q.status = 'published' AND q.external_post_id = p_facebook_post_id THEN
    RETURN private.dawah_confirm_publish_core(p_queue_id, p_slot_id, p_facebook_post_id);
  END IF;

  PERFORM 1 FROM public.autopost_slots WHERE id = p_slot_id FOR UPDATE;
  PERFORM 1 FROM private.dawah_content_queue WHERE id = p_queue_id FOR UPDATE;

  SELECT * INTO v_run
  FROM private.dawah_slot_runs
  WHERE queue_id = p_queue_id
    AND slot_id = p_slot_id
    AND status IN ('claimed', 'post_recorded')
  ORDER BY claimed_at DESC NULLS LAST
  LIMIT 1
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active slot run evidence for this queue item; resolve it through reconciliation';
  END IF;
  IF v_run.facebook_post_id IS NOT NULL AND v_run.facebook_post_id <> p_facebook_post_id THEN
    RAISE EXCEPTION 'Facebook post ID does not match the recorded slot run';
  END IF;

  IF v_run.card_id IS NOT NULL THEN
    v_val := private.dawah_validate_card(p_queue_id);
    v_ok := coalesce((v_val ->> 'valid')::boolean, false)
            AND coalesce((v_val ->> 'card_id')::uuid = v_run.card_id, false)
            AND coalesce((v_val ->> 'card_hash') = v_run.card_hash, false);
  ELSE
    v_ok := NULL;
  END IF;

  v_reason := CASE WHEN v_ok IS FALSE
    THEN 'The approved card changed between claim and confirmation: ' || coalesce(v_val ->> 'reason', 'changed')
    ELSE NULL END;

  UPDATE private.dawah_slot_runs
  SET evidence_ok = v_ok,
      last_reason = v_reason,
      status = CASE WHEN v_ok IS FALSE THEN 'needs_reconciliation' ELSE status END,
      updated_at = pg_catalog.now()
  WHERE id = v_run.id;

  IF v_ok IS FALSE THEN
    INSERT INTO private.dawah_reconciliation_log(
      queue_id, slot_run_id, event, facebook_post_id, detail, actor
    ) VALUES (
      p_queue_id, v_run.id, 'card_binding_anomaly', p_facebook_post_id, v_reason, 'system'
    );
    RETURN pg_catalog.jsonb_build_object(
      'success', false, 'status', 'needs_reconciliation',
      'slot_run_id', v_run.id, 'reason', v_reason
    );
  END IF;

  v_result := private.dawah_confirm_publish_core(p_queue_id, p_slot_id, p_facebook_post_id);
  RETURN v_result || pg_catalog.jsonb_build_object(
    'slot_run_id', v_run.id,
    'card_evidence_ok', v_ok
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.dawah_worker_finish_comment_job(p_job_id uuid, p_comment_id text, p_error text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;
  RETURN private.dawah_finish_comment_job(p_job_id, p_comment_id, p_error);
END;
$function$;