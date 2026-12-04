-- Manual-only Facebook publishing. Primary posts require a human action; comments may follow only a manually confirmed post.

CREATE OR REPLACE FUNCTION private.dawah_claim_next_content(p_slot_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_slot public.autopost_slots%rowtype;
  v_item private.dawah_content_queue%rowtype;
  v_run record;
  v_now timestamptz := pg_catalog.now();
  v_local timestamp := (pg_catalog.now() at time zone 'Asia/Dhaka');
  v_token uuid := pg_catalog.gen_random_uuid();
  v_match jsonb;
  v_run_date date;
  v_slot_time text;
  v_card jsonb;
  v_expected_status text;
  v_expected_reviewed_by uuid;
  v_expected_reviewed_at timestamptz;
  v_expected_content_type text;
  v_expected_rights_verified boolean;
  v_expected_rights_evidence_url text;
  v_expected_arabic_verified boolean;
  v_expected_arabic_evidence_url text;
  v_new_run_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'service role required';
  end if;

  -- Main Facebook publication is permanently manual-only.
  return pg_catalog.jsonb_build_object('status', 'manual_only_disabled');

  if not exists (
    select 1 from private.dawah_settings
    where automation_enabled = true and timezone = 'Asia/Dhaka'
  ) then
    return pg_catalog.jsonb_build_object('status', 'paused');
  end if;

  select * into v_slot
  from public.autopost_slots
  where id = p_slot_id and enabled = true
  for update;
  if not found then
    return pg_catalog.jsonb_build_object('status', 'slot_disabled_or_missing');
  end if;

  perform private.dawah_sweep_stale_claims();

  v_match := private.dawah_match_slot_instance(v_slot.schedule_time, v_local);
  if v_match is null then
    return pg_catalog.jsonb_build_object('status', 'not_scheduled_now', 'clock', pg_catalog.to_char(v_local, 'HH24:MI'));
  end if;
  v_run_date := (v_match ->> 'run_date')::date;
  v_slot_time := v_match ->> 'slot_time';

  select * into v_run
  from private.dawah_slot_runs
  where slot_id = p_slot_id and run_date = v_run_date and slot_time = v_slot_time
  for update;
  if found then
    if v_run.status = 'claimed' then
      return pg_catalog.jsonb_build_object('status', 'slot_already_claimed', 'run_id', v_run.id, 'run_date', v_run_date, 'slot_time', v_slot_time);
    elsif v_run.status in ('post_recorded', 'published') then
      return pg_catalog.jsonb_build_object('status', 'slot_already_processed', 'run_id', v_run.id, 'run_date', v_run_date, 'slot_time', v_slot_time);
    elsif v_run.status = 'needs_reconciliation' then
      return pg_catalog.jsonb_build_object('status', 'slot_needs_reconciliation', 'run_id', v_run.id, 'run_date', v_run_date, 'slot_time', v_slot_time);
    elsif v_run.status = 'released' and v_run.attempt_count >= 3 then
      return pg_catalog.jsonb_build_object('status', 'slot_attempts_exhausted', 'run_id', v_run.id, 'run_date', v_run_date, 'slot_time', v_slot_time);
    end if;
  end if;

  select * into v_item
  from private.dawah_content_queue q
  where q.source_name = v_slot.source_name
    and q.sequence_no = v_slot.next_sequence
    and q.status in ('approved', 'scheduled')
    and (q.scheduled_at is null or q.scheduled_at <= v_now)
    and q.worker_claim_token is null
    and q.reviewed_at is not null
    and (q.reviewed_by is not null or q.review_method = 'automated_source_verified')
    and q.arabic_source_verified IS TRUE
    and nullif(pg_catalog.btrim(q.arabic_source_evidence_url),'') IS NOT NULL
    and (q.content_type <> 'quran' OR (q.arabic_source_version='Uthmani 1.1' AND q.arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af'))
    and (q.content_type <> 'hadith' OR (q.source_rights_verified IS TRUE AND nullif(pg_catalog.btrim(q.rights_evidence_url),'') IS NOT NULL))
  order by q.created_at
  limit 1
  for update skip locked;
  if not found then
    select q.status, q.reviewed_by, q.reviewed_at, q.content_type, q.source_rights_verified, q.rights_evidence_url, q.arabic_source_verified, q.arabic_source_evidence_url
      into v_expected_status, v_expected_reviewed_by, v_expected_reviewed_at, v_expected_content_type, v_expected_rights_verified, v_expected_rights_evidence_url, v_expected_arabic_verified, v_expected_arabic_evidence_url
    from private.dawah_content_queue q
    where q.source_name = v_slot.source_name and q.sequence_no = v_slot.next_sequence
    limit 1;
    return pg_catalog.jsonb_build_object(
      'status', CASE
        WHEN v_expected_status IN ('approved','scheduled') AND v_expected_content_type='hadith' AND
             (v_expected_rights_verified IS NOT TRUE OR nullif(pg_catalog.btrim(v_expected_rights_evidence_url),'') IS NULL)
          THEN 'rights_review_required'
        WHEN v_expected_status IN ('approved','scheduled') AND
             (v_expected_arabic_verified IS NOT TRUE OR nullif(pg_catalog.btrim(v_expected_arabic_evidence_url),'') IS NULL)
          THEN 'source_review_required'
        WHEN v_expected_status IN ('approved','scheduled') AND
             (v_expected_reviewed_by IS NULL OR v_expected_reviewed_at IS NULL)
          THEN 'review_required'
        ELSE 'no_approved_content' END,
      'expected_sequence', v_slot.next_sequence,
      'expected_item_status', v_expected_status,
      'reviewed_by', v_expected_reviewed_by,
      'reviewed_at', v_expected_reviewed_at,
      'content_type', v_expected_content_type,
      'source_rights_verified', v_expected_rights_verified,
      'rights_evidence_url', v_expected_rights_evidence_url,
      'arabic_source_verified', v_expected_arabic_verified,
      'arabic_source_evidence_url', v_expected_arabic_evidence_url
    );
  end if;

  -- Mandatory approved-card gate. An item whose Facebook post already exists only needs
  -- confirmation, so the gate applies to items that still have to be published.
  if v_item.external_post_id is null then
    v_card := private.dawah_validate_card(v_item.id);
    if not coalesce((v_card ->> 'valid')::boolean, false) then
      insert into private.dawah_slot_runs (slot_id, run_date, slot_time, status, queue_id, last_reason, requested_at, updated_at)
      values (p_slot_id, v_run_date, v_slot_time, 'no_card', v_item.id, v_card ->> 'reason', v_now, v_now)
      on conflict (slot_id, run_date, slot_time) do update
        set status = 'no_card', queue_id = excluded.queue_id, last_reason = excluded.last_reason, updated_at = v_now;
      return pg_catalog.jsonb_build_object('status', 'no_approved_card', 'reason', v_card ->> 'reason',
                                           'queue_id', v_item.id, 'expected_sequence', v_slot.next_sequence,
                                           'run_date', v_run_date, 'slot_time', v_slot_time);
    end if;
  end if;

  update private.dawah_content_queue
  set worker_claim_token = v_token,
      worker_claimed_at = v_now,
      publish_attempts = publish_attempts + 1,
      last_publish_attempt_at = v_now,
      error_message = null,
      updated_at = v_now
  where id = v_item.id;

  insert into private.dawah_slot_runs (slot_id, run_date, slot_time, status, queue_id, claim_token, attempt_count,
                                       card_id, card_hash, card_png_path, requested_at, claimed_at, updated_at)
  values (p_slot_id, v_run_date, v_slot_time, 'claimed', v_item.id, v_token, 1,
          (v_card ->> 'card_id')::uuid, v_card ->> 'card_hash', v_card ->> 'png_path', v_now, v_now, v_now)
  on conflict (slot_id, run_date, slot_time) do update
    set status = 'claimed', queue_id = excluded.queue_id, claim_token = excluded.claim_token,
        attempt_count = private.dawah_slot_runs.attempt_count + 1,
        card_id = excluded.card_id, card_hash = excluded.card_hash, card_png_path = excluded.card_png_path,
        card_url_issued_at = null, facebook_post_id = null, evidence_ok = null, last_reason = null, error = null,
        claimed_at = v_now, post_recorded_at = null, completed_at = null, updated_at = v_now
  returning id into v_new_run_id;

  return pg_catalog.jsonb_build_object(
    'status', 'claimed',
    'queue_id', v_item.id,
    'claim_token', v_token,
    'slot_id', p_slot_id,
    'content_type', v_item.content_type,
    'source_name', v_item.source_name,
    'sequence_no', v_item.sequence_no,
    'arabic_text', v_item.arabic_text,
    'bismillah_text', v_item.bismillah_text,
    'tanzil_arabic_text', v_item.tanzil_arabic_text,
    'arabic_source_sha256', v_item.arabic_source_sha256,
    'arabic_source_version', v_item.arabic_source_version,
    'bengali_translation', v_item.bengali_translation,
    'footnotes', v_item.footnotes,
    'source_rights_verified', v_item.source_rights_verified,
    'rights_evidence_url', v_item.rights_evidence_url,
    'arabic_source_verified', v_item.arabic_source_verified,
    'arabic_source_evidence_url', v_item.arabic_source_evidence_url,
    'reference_text', v_item.reference_text,
    'card_text', v_item.card_text,
    'tafsir_ibn_kathir', v_item.tafsir_ibn_kathir,
    'tafhimul_quran', v_item.tafhimul_quran,
    'explanation_one', v_item.explanation_one,
    'explanation_two', v_item.explanation_two,
    'source_links', v_item.source_links,
    'translation_source', v_item.translation_source,
    'arabic_source', v_item.arabic_source,
    'external_post_id', v_item.external_post_id,
    'external_comment_one_id', v_item.external_comment_one_id,
    'external_comment_two_id', v_item.external_comment_two_id,
    'external_comment_three_id', v_item.external_comment_three_id,
    'external_comment_four_id', v_item.external_comment_four_id,
    'external_comment_five_id', v_item.external_comment_five_id,
    'run_id', v_new_run_id,
    'run_date', v_run_date,
    'slot_time', v_slot_time,
    'card_id', v_card ->> 'card_id',
    'card_hash', v_card ->> 'card_hash',
    'card_png_path', v_card ->> 'png_path',
    'card_size_key', v_card ->> 'size_key'
  );
end;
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

  -- Only comments for administrator-confirmed human posts are queued here.
  UPDATE private.dawah_comment_jobs
  SET status = 'failed',
      last_error = coalesce(nullif(last_error, ''), 'Maximum comment attempts reached; manual reconciliation required'),
      locked_until = NULL,
      updated_at = pg_catalog.now()
  WHERE status IN ('pending', 'processing')
    AND attempts >= 5
    AND external_comment_id IS NULL
    AND (status = 'pending' OR locked_until < pg_catalog.now());

  SELECT * INTO j
  FROM private.dawah_comment_jobs
  WHERE ((status = 'pending' AND due_at <= pg_catalog.now())
      OR (status = 'processing' AND locked_until < pg_catalog.now()))
    AND (external_comment_id IS NOT NULL OR attempts < 5)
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

CREATE OR REPLACE FUNCTION public.dawah_update_settings(p_mode text, p_automation_enabled boolean)
 RETURNS TABLE(publishing_mode text, timezone text, automation_enabled boolean, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
begin
  if p_mode not in ('auto','approval') or p_automation_enabled is distinct from false then
    raise exception 'Automatic Facebook publishing is disabled; use the manual publication workflow';
  end if;
  return query
    update private.dawah_settings
    set publishing_mode = p_mode,
        automation_enabled = false,
        updated_at = now()
    where id = 1
    returning dawah_settings.publishing_mode, dawah_settings.timezone,
              dawah_settings.automation_enabled, dawah_settings.updated_at;
end;
$function$;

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
      'source_links', q.source_links, 'card_text', q.card_text,
      'commentary', q.commentary, 'content_type', q.content_type,
      'source_name', q.source_name,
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

CREATE OR REPLACE FUNCTION public.dawah_manual_confirm_publish(p_actor uuid, p_queue_id uuid, p_facebook_post_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  q private.dawah_content_queue%rowtype;
  v_card jsonb;
  v_role text;
  v_now timestamptz := pg_catalog.now();
  v_comments text[];
  v_comment text;
  v_commentary text;
  v_queued integer := 0;
  v_i integer := 0;
  v_source_list text;
  v_tanzil_notice text := $tanzil$
Tanzil Quran Text (Uthmani, Version 1.1)
Copyright (C) 2007-2026 Tanzil Project
License: Creative Commons Attribution 3.0

This copy of the Quran text is carefully produced, highly verified and continuously monitored by a group of specialists at Tanzil Project.

TERMS OF USE:
- Permission is granted to copy and distribute verbatim copies of this text, but CHANGING IT IS NOT ALLOWED.
- This Quran text can be used in any website or application, provided that its source (Tanzil Project) is clearly indicated, and a link is made to tanzil.net to enable users to keep track of changes.
- This copyright notice shall be included in all verbatim copies of the text, and shall be reproduced appropriately in all files derived from or containing substantial portion of this text.
- Please check updates at: http://tanzil.net/updates/
$tanzil$;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required';
  END IF;
  v_role := private.dawah_card_assert_staff(p_actor);
  IF v_role <> 'admin' THEN
    RAISE EXCEPTION 'administrator access required' USING errcode='42501';
  END IF;
  IF p_facebook_post_id IS NULL OR p_facebook_post_id !~ '^1474802262379886_[0-9]{8,}$' THEN
    RAISE EXCEPTION 'A Facebook post ID from the Dawah.com page is required';
  END IF;

  SELECT * INTO q FROM private.dawah_content_queue WHERE id=p_queue_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Queue item not found' USING errcode='P0002'; END IF;
  IF q.status='published' AND q.external_post_id=p_facebook_post_id THEN
    RETURN pg_catalog.jsonb_build_object('success',true,'status','already_published','queue_id',q.id,'queued_comments',0);
  END IF;
  IF q.status NOT IN ('approved','scheduled') THEN RAISE EXCEPTION 'Only approved content can be manually confirmed'; END IF;
  IF q.external_post_id IS NOT NULL OR q.worker_claim_token IS NOT NULL THEN
    RAISE EXCEPTION 'This item already has a Facebook post or an active publisher claim';
  END IF;
  IF EXISTS (SELECT 1 FROM private.dawah_comment_jobs WHERE queue_id=q.id) THEN
    RAISE EXCEPTION 'Comment jobs already exist for this item; manual reconciliation is required';
  END IF;
  IF q.arabic_source_verified IS NOT TRUE OR nullif(pg_catalog.btrim(coalesce(q.arabic_source_evidence_url,'')), '') IS NULL THEN
    RAISE EXCEPTION 'The Arabic primary source and its reference link are required';
  END IF;
  IF q.content_type='quran' THEN
    IF q.arabic_source_version IS DISTINCT FROM 'Uthmani 1.1'
       OR q.arabic_source_sha256 IS DISTINCT FROM 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af' THEN
      RAISE EXCEPTION 'Quran Arabic must use the cited Tanzil Uthmani 1.1 source';
    END IF;
  ELSIF q.content_type='hadith' THEN
    IF q.source_rights_verified IS NOT TRUE OR nullif(pg_catalog.btrim(coalesce(q.rights_evidence_url,'')), '') IS NULL THEN
      RAISE EXCEPTION 'Hadith translation reuse permission and its evidence URL are required';
    END IF;
    IF nullif(pg_catalog.btrim(coalesce(q.card_text,'')), '') IS NULL THEN
      RAISE EXCEPTION 'Hadith narrator and source details are required in the Facebook caption';
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported content type';
  END IF;
  IF nullif(pg_catalog.btrim(coalesce(q.arabic_text,'')), '') IS NULL
     OR nullif(pg_catalog.btrim(coalesce(q.bengali_translation,'')), '') IS NULL
     OR nullif(pg_catalog.btrim(coalesce(q.translation_source,'')), '') IS NULL
     OR nullif(pg_catalog.btrim(coalesce(q.reference_text,'')), '') IS NULL THEN
    RAISE EXCEPTION 'Arabic text, verbatim primary translation, translator/source credit and reference are required';
  END IF;

  v_card := private.dawah_validate_card(q.id);
  IF coalesce((v_card ->> 'valid')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'An approved, unchanged photo card is required: %', coalesce(v_card ->> 'reason','card_invalid');
  END IF;

  IF q.content_type='quran' THEN
    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one,'')), '') IS NULL THEN
      RAISE EXCEPTION 'The London Academy secondary translation is required for the first comment';
    END IF;
    v_source_list := coalesce(
      nullif(pg_catalog.array_to_string(q.source_links,E'\n'),''),
      'Tafhimul Quran: https://tafheemulquranbangla.com/tafheem-online/' || E'\n' || 'Tanzil Project: https://tanzil.net/'
    );
    v_comments := ARRAY[
      'দ্বিতীয় বাংলা অনুবাদ — লন্ডন একাডেমি' || E'\n' ||
      'অনুবাদক: হাফেয মুনির উদ্দিন আহমেদ; প্রকাশক: আল কোরআন একাডেমি পাবলিকেশন্স।' ||
      E'\n\n' || q.explanation_one,
      'সূত্র ও পাঠ-সহায়ক লিংক:' || E'\n' || v_source_list ||
      CASE WHEN nullif(pg_catalog.btrim(coalesce(q.footnotes,'')), '') IS NOT NULL THEN E'\n\nমূল উৎসের পাদটীকা:' || E'\n' || q.footnotes ELSE '' END ||
      E'\n\n' || v_tanzil_notice
    ];
  ELSE
    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one,'')), '') IS NULL
       OR nullif(pg_catalog.btrim(coalesce(q.explanation_two,'')), '') IS NULL THEN
      RAISE EXCEPTION 'Two additional Hadith source references are required in the comments';
    END IF;
    v_comments := ARRAY[q.explanation_one,q.explanation_two];
  END IF;
  IF coalesce(pg_catalog.array_length(v_comments,1),0)<1 OR EXISTS (
    SELECT 1 FROM unnest(v_comments) AS c WHERE nullif(pg_catalog.btrim(c),'') IS NULL
  ) THEN RAISE EXCEPTION 'Required source comments are missing'; END IF;

  v_commentary := pg_catalog.concat_ws(E'\n\n',nullif(q.commentary,''),nullif(q.tafhimul_quran,''),nullif(q.tafsir_ibn_kathir,''));
  INSERT INTO public.dawah_public_content(
    content_type,source_name,sequence_no,arabic_text,bismillah_text,tanzil_arabic_text,
    arabic_source_sha256,arabic_source_version,bengali_translation,
    footnotes,translation_source,arabic_source,source_links,
    arabic_source_verified,arabic_source_evidence_url,source_rights_verified,rights_evidence_url,
    commentary,reference_text,card_text,is_published,published_at
  )
  VALUES (
    q.content_type,q.source_name,q.sequence_no,q.arabic_text,q.bismillah_text,q.tanzil_arabic_text,
    q.arabic_source_sha256,q.arabic_source_version,q.bengali_translation,
    q.footnotes,q.translation_source,q.arabic_source,q.source_links,
    q.arabic_source_verified,q.arabic_source_evidence_url,q.source_rights_verified,q.rights_evidence_url,
    v_commentary,q.reference_text,q.card_text,true,v_now
  )
  ON CONFLICT(source_name,sequence_no) DO UPDATE
    SET is_published=true,published_at=excluded.published_at
    WHERE public.dawah_public_content.is_published=false;

  UPDATE private.dawah_content_queue
  SET status='published',external_post_id=p_facebook_post_id,published_at=v_now,
      worker_claim_token=NULL,worker_claimed_at=NULL,updated_at=v_now
  WHERE id=q.id;

  FOREACH v_comment IN ARRAY v_comments LOOP
    v_i:=v_i+1;
    INSERT INTO private.dawah_comment_jobs(
      queue_id,facebook_post_id,comment_number,comment_text,status,due_at,attempts,created_at,updated_at
    )
    VALUES(q.id,p_facebook_post_id,v_i,v_comment,'pending',v_now+pg_catalog.make_interval(mins => (v_i-1)*2),0,v_now,v_now);
    v_queued:=v_queued+1;
  END LOOP;

  RETURN pg_catalog.jsonb_build_object(
    'success',true,'status','manual_published','queue_id',q.id,
    'facebook_post_id',p_facebook_post_id,'queued_comments',v_queued
  );
END;
$function$;

UPDATE private.dawah_settings SET automation_enabled = false, updated_at = now() WHERE id = 1;

UPDATE public.autopost_slots SET enabled = false, updated_at = now();