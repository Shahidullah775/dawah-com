-- Restore scheduled automated publication. Translation sources are stored independently; no cross-translation exact-match gate is used.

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
  v_expected_explanation_one text;
  v_expected_explanation_two text;
  v_expected_arabic_verified boolean;
  v_expected_arabic_evidence_url text;
  v_new_run_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'service role required';
  end if;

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
    and q.reviewed_by is not null
    and q.reviewed_at is not null
    and q.arabic_source_verified IS TRUE
    and nullif(pg_catalog.btrim(q.arabic_source_evidence_url),'') IS NOT NULL
    and (q.content_type <> 'hadith' OR
         (nullif(pg_catalog.btrim(q.explanation_one),'') IS NOT NULL AND nullif(pg_catalog.btrim(q.explanation_two),'') IS NOT NULL))
    and (q.content_type <> 'quran' OR nullif(pg_catalog.btrim(q.explanation_one),'') IS NOT NULL)
    and nullif(pg_catalog.btrim(q.translation_source),'') IS NOT NULL
  order by q.created_at
  limit 1
  for update skip locked;
  if not found then
    select q.status, q.reviewed_by, q.reviewed_at, q.content_type, q.source_rights_verified, q.rights_evidence_url, q.explanation_one, q.explanation_two, q.arabic_source_verified, q.arabic_source_evidence_url
      into v_expected_status, v_expected_reviewed_by, v_expected_reviewed_at, v_expected_content_type, v_expected_rights_verified, v_expected_rights_evidence_url, v_expected_explanation_one, v_expected_explanation_two, v_expected_arabic_verified, v_expected_arabic_evidence_url
    from private.dawah_content_queue q
    where q.source_name = v_slot.source_name and q.sequence_no = v_slot.next_sequence
    limit 1;
    return pg_catalog.jsonb_build_object(
      'status', CASE
        WHEN v_expected_status IN ('approved','scheduled') AND v_expected_content_type='hadith' AND
             (nullif(pg_catalog.btrim(v_expected_explanation_one),'') IS NULL OR nullif(pg_catalog.btrim(v_expected_explanation_two),'') IS NULL)
          THEN 'hadith_sources_required'
        WHEN v_expected_status IN ('approved','scheduled') AND v_expected_content_type='quran' AND
             nullif(pg_catalog.btrim(v_expected_explanation_one),'') IS NULL
          THEN 'secondary_translation_required'
        WHEN v_expected_status IN ('approved','scheduled') AND nullif(pg_catalog.btrim((SELECT q2.translation_source FROM private.dawah_content_queue q2 WHERE q2.source_name = v_slot.source_name AND q2.sequence_no = v_slot.next_sequence LIMIT 1)),'') IS NULL
          THEN 'primary_translation_source_required'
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

  IF NOT EXISTS (
    SELECT 1 FROM private.dawah_settings WHERE automation_enabled = true
  ) THEN
    RETURN pg_catalog.jsonb_build_object('status', 'paused');
  END IF;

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

CREATE OR REPLACE FUNCTION public.dawah_queue_mutate(p_actor uuid, p_action text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  v_role text;
  v_mode text;
  v_id uuid;
  v_row private.dawah_content_queue%rowtype;
  v_status text;
  v_source_links text[];
  v_now timestamptz := now();
begin
  select role into v_role from private.dawah_staff_roles where user_id = p_actor;
  if v_role not in ('admin','moderator') then
    raise exception 'staff access required' using errcode = '42501';
  end if;

  if p_payload ? 'source_links' and jsonb_typeof(p_payload->'source_links') <> 'array' then
    raise exception 'source_links must be an array of URLs' using errcode = '22023';
  end if;
  if p_payload ? 'source_links' then
    select coalesce(array_agg(value), '{}'::text[]) into v_source_links
    from jsonb_array_elements_text(p_payload->'source_links') as x(value)
    where trim(value) <> '';
  end if;

  if p_action = 'create' then
    if coalesce(p_payload->>'content_type','') not in ('quran','hadith')
       or nullif(trim(p_payload->>'source_name'),'') is null
       or coalesce((p_payload->>'sequence_no')::integer,0) < 1
       or nullif(trim(p_payload->>'arabic_text'),'') is null
       or nullif(trim(p_payload->>'bengali_translation'),'') is null
       or nullif(trim(p_payload->>'reference_text'),'') is null then
      raise exception 'required content fields missing' using errcode = '22023';
    end if;
    select publishing_mode into v_mode from private.dawah_settings where id=1;
    v_status := case when v_mode='approval' then 'pending_approval' else 'approved' end;
    insert into private.dawah_content_queue(
      content_type, source_name, sequence_no, arabic_text, bengali_translation, footnotes,
      source_rights_verified, rights_evidence_url, arabic_source_verified, arabic_source_evidence_url,
      bismillah_text, tanzil_arabic_text, source_arabic_text, arabic_source_sha256, arabic_source_version,
      commentary, reference_text, card_text, status, created_by,
      tafsir_ibn_kathir, tafhimul_quran, explanation_one, explanation_two,
      source_links, translation_source, arabic_source
    ) values (
      p_payload->>'content_type', trim(p_payload->>'source_name'),
      (p_payload->>'sequence_no')::integer, p_payload->>'arabic_text',
      p_payload->>'bengali_translation', nullif(p_payload->>'footnotes',''),
      coalesce((p_payload->>'source_rights_verified')::boolean,false), nullif(p_payload->>'rights_evidence_url',''),
      coalesce((p_payload->>'arabic_source_verified')::boolean,false), nullif(p_payload->>'arabic_source_evidence_url',''),
      nullif(p_payload->>'bismillah_text',''), nullif(p_payload->>'tanzil_arabic_text',''), nullif(p_payload->>'source_arabic_text',''),
      nullif(p_payload->>'arabic_source_sha256',''), nullif(p_payload->>'arabic_source_version',''),
      nullif(p_payload->>'commentary',''),
      trim(p_payload->>'reference_text'), nullif(p_payload->>'card_text',''),
      v_status, p_actor,
      nullif(p_payload->>'tafsir_ibn_kathir',''),
      nullif(p_payload->>'tafhimul_quran',''),
      nullif(p_payload->>'explanation_one',''),
      nullif(p_payload->>'explanation_two',''),
      coalesce(v_source_links, '{}'::text[]),
      nullif(p_payload->>'translation_source',''),
      nullif(p_payload->>'arabic_source','')
    ) returning * into v_row;
    insert into private.dawah_moderator_activity(actor_user_id,content_id,action,details)
    values (p_actor,v_row.id,'create',jsonb_build_object('status',v_status));
    return to_jsonb(v_row);

  elsif p_action = 'update' then
    v_id := (p_payload->>'id')::uuid;
    select * into v_row from private.dawah_content_queue where id=v_id for update;
    if not found then raise exception 'content not found' using errcode='P0002'; end if;
    if v_row.status = 'published' OR v_row.external_post_id IS NOT NULL then
      raise exception 'content is locked after publication or Facebook post creation' using errcode='42501';
    end if;
    update private.dawah_content_queue set
      content_type = coalesce(p_payload->>'content_type',content_type),
      source_name = coalesce(nullif(trim(p_payload->>'source_name'),''),source_name),
      sequence_no = coalesce((p_payload->>'sequence_no')::integer,sequence_no),
      arabic_text = coalesce(p_payload->>'arabic_text',arabic_text),
      bengali_translation = coalesce(p_payload->>'bengali_translation',bengali_translation),
      footnotes = case when p_payload ? 'footnotes' then nullif(p_payload->>'footnotes','') else footnotes end,
      source_rights_verified = case when p_payload ? 'source_rights_verified' then coalesce((p_payload->>'source_rights_verified')::boolean,false) else source_rights_verified end,
      rights_evidence_url = case when p_payload ? 'rights_evidence_url' then nullif(p_payload->>'rights_evidence_url','') else rights_evidence_url end,
      arabic_source_verified = case
        when p_payload ? 'arabic_text' and p_payload->>'arabic_text' is distinct from arabic_text then false
        when p_payload ? 'arabic_source_verified' then coalesce((p_payload->>'arabic_source_verified')::boolean,false)
        else arabic_source_verified end,
      arabic_source_evidence_url = case
        when p_payload ? 'arabic_text' and p_payload->>'arabic_text' is distinct from arabic_text then null
        when p_payload ? 'arabic_source_evidence_url' then nullif(p_payload->>'arabic_source_evidence_url','')
        else arabic_source_evidence_url end,
      commentary = case when p_payload ? 'commentary' then nullif(p_payload->>'commentary','') else commentary end,
      reference_text = coalesce(nullif(trim(p_payload->>'reference_text'),''),reference_text),
      card_text = case when p_payload ? 'card_text' then nullif(p_payload->>'card_text','') else card_text end,
      tafsir_ibn_kathir = case when p_payload ? 'tafsir_ibn_kathir' then nullif(p_payload->>'tafsir_ibn_kathir','') else tafsir_ibn_kathir end,
      tafhimul_quran = case when p_payload ? 'tafhimul_quran' then nullif(p_payload->>'tafhimul_quran','') else tafhimul_quran end,
      explanation_one = case when p_payload ? 'explanation_one' then nullif(p_payload->>'explanation_one','') else explanation_one end,
      explanation_two = case when p_payload ? 'explanation_two' then nullif(p_payload->>'explanation_two','') else explanation_two end,
      source_links = case when p_payload ? 'source_links' then coalesce(v_source_links, '{}'::text[]) else source_links end,
      translation_source = case when p_payload ? 'translation_source' then nullif(p_payload->>'translation_source','') else translation_source end,
      arabic_source = case when p_payload ? 'arabic_source' then nullif(p_payload->>'arabic_source','') else arabic_source end,
      updated_at = v_now
    where id=v_id returning * into v_row;
    insert into private.dawah_moderator_activity(actor_user_id,content_id,action,details)
    values (p_actor,v_row.id,'edit','{}'::jsonb);
    return to_jsonb(v_row);

  elsif p_action in ('approve','reject') then
    v_id := (p_payload->>'id')::uuid;
    select * into v_row from private.dawah_content_queue where id=v_id for update;
    if not found then raise exception 'content not found' using errcode='P0002'; end if;
    if p_action='approve' then
      if v_row.arabic_source_verified IS NOT TRUE OR nullif(trim(v_row.arabic_source_evidence_url),'') IS NULL THEN
        raise exception 'Arabic source verification and evidence URL are required before approval' using errcode='42501';
      end if;
      if v_row.content_type='quran' AND
         (v_row.arabic_source_version IS DISTINCT FROM 'Uthmani 1.1' OR
          v_row.arabic_source_sha256 IS DISTINCT FROM 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af') THEN
        raise exception 'Quran Arabic must use the pinned Tanzil Uthmani 1.1 source' using errcode='42501';
      end if;
      if nullif(trim(v_row.translation_source),'') IS NULL THEN
        raise exception 'Primary translation/source attribution is required before approval' using errcode='42501';
      end if;
      if v_row.content_type='quran' AND nullif(trim(v_row.explanation_one),'') IS NULL THEN
        raise exception 'The second Quran translation for the comments is required before approval' using errcode='42501';
      end if;
      if v_row.content_type='hadith' AND
         (nullif(trim(v_row.explanation_one),'') IS NULL OR nullif(trim(v_row.explanation_two),'') IS NULL) THEN
        raise exception 'Two additional Hadith source comments are required before approval' using errcode='42501';
      end if;
    end if;
    v_status := case when p_action='approve' then 'approved' else 'rejected' end;
    update private.dawah_content_queue set status=v_status, reviewed_by=p_actor,
      reviewed_at=v_now, updated_at=v_now
    where id=v_id and status in ('draft','pending_approval','rejected')
    returning * into v_row;
    if not found then raise exception 'content cannot be reviewed in its current state' using errcode='22023'; end if;
    insert into private.dawah_moderator_activity(actor_user_id,content_id,action,details)
    values (p_actor,v_row.id,p_action,jsonb_build_object('status',v_status));
    return to_jsonb(v_row);

  elsif p_action = 'schedule' then
    v_id := (p_payload->>'id')::uuid;
    if nullif(p_payload->>'scheduled_at','') is null then
      raise exception 'scheduled_at is required' using errcode='22023';
    end if;
    select * into v_row from private.dawah_content_queue where id=v_id for update;
    if not found then raise exception 'content not found' using errcode='P0002'; end if;
    if v_row.arabic_source_verified IS NOT TRUE OR nullif(trim(v_row.arabic_source_evidence_url),'') IS NULL THEN
      raise exception 'Arabic source verification and evidence URL are required before scheduling' using errcode='42501';
    end if;
    if v_row.content_type='quran' AND
       (v_row.arabic_source_version IS DISTINCT FROM 'Uthmani 1.1' OR
        v_row.arabic_source_sha256 IS DISTINCT FROM 'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af') THEN
      raise exception 'Quran Arabic must use the pinned Tanzil Uthmani 1.1 source' using errcode='42501';
    end if;
    if v_row.content_type='hadith' AND
       (v_row.source_rights_verified IS NOT TRUE OR nullif(trim(v_row.rights_evidence_url),'') IS NULL) THEN
      raise exception 'Hadith source rights must be verified and evidence URL supplied before scheduling' using errcode='42501';
    end if;
    update private.dawah_content_queue set status='scheduled',
      scheduled_at=(p_payload->>'scheduled_at')::timestamptz, updated_at=v_now
    where id=v_id and status='approved' and reviewed_by is not null and reviewed_at is not null
    returning * into v_row;
    if not found then raise exception 'only human-reviewed approved content can be scheduled' using errcode='22023'; end if;
    insert into private.dawah_moderator_activity(actor_user_id,content_id,action,details)
    values (p_actor,v_row.id,'schedule',jsonb_build_object('scheduled_at',v_row.scheduled_at));
    return to_jsonb(v_row);
  else
    raise exception 'unsupported action' using errcode='22023';
  end if;
end;
$function$;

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
    v_ayah_url := 'https://quran.com/' || v_ref_parts[1] || ':' || v_ref_parts[2];
    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one,'')), '') IS NULL THEN
      RAISE EXCEPTION 'The second Quran translation for the comments is required';
    END IF;
    v_comments := ARRAY[
      'দ্বিতীয় বাংলা অনুবাদ — লন্ডন একাডেমি (হাফেয মুনির উদ্দিন আহমেদ; আল কোরআন একাডেমি পাবলিকেশন্স)'
        || E'\n\n' || q.explanation_one,
      pg_catalog.concat_ws(E'\n\n',
        CASE WHEN coalesce(array_length(q.source_links,1),0)>0
          THEN 'অতিরিক্ত নির্ভরযোগ্য উৎস:' || E'\n' || pg_catalog.array_to_string(q.source_links,E'\n')
          ELSE NULL END,
        CASE WHEN nullif(q.footnotes,'') IS NOT NULL
          THEN 'মূল উৎসের পাদটীকা:' || E'\n' || q.footnotes ELSE NULL END,
        'আয়াতের তথ্য: ' || v_ayah_url,
        'আরবি মূল পাঠ: Tanzil Project (Uthmani 1.1) — https://tanzil.net/',
        'বাংলা মূল অনুবাদের উৎস: ' || q.translation_source,
        E'PLEASE DO NOT REMOVE OR CHANGE THIS COPYRIGHT BLOCK\n\nTanzil Quran Text (Uthmani, Version 1.1)\nCopyright (C) 2007-2026 Tanzil Project\nLicense: Creative Commons Attribution 3.0\n\nThis copy of the Quran text is carefully produced, highly verified and continuously monitored by a group of specialists at Tanzil Project.\n\nTERMS OF USE:\n- Permission is granted to copy and distribute verbatim copies of this text, but CHANGING IT IS NOT ALLOWED.\n- This Quran text can be used in any website or application, provided that its source (Tanzil Project) is clearly indicated, and a link is made to tanzil.net to enable users to keep track of changes.\n- This copyright notice shall be included in all verbatim copies of the text, and shall be reproduced appropriately in all files derived from or containing substantial portion of this text.\n- Please check updates at: http://tanzil.net/updates/'
      )
    ];
  ELSE
    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one, '')), '') IS NULL
       OR nullif(pg_catalog.btrim(coalesce(q.explanation_two, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Two additional Hadith source comments are required before publication';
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

CREATE OR REPLACE FUNCTION public.dawah_update_settings(p_mode text, p_automation_enabled boolean)
 RETURNS TABLE(publishing_mode text, timezone text, automation_enabled boolean, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
begin
  if p_mode not in ('auto','approval') or p_automation_enabled is null then
    raise exception 'Invalid settings';
  end if;
  return query
    update private.dawah_settings
    set publishing_mode = p_mode,
        automation_enabled = p_automation_enabled,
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

UPDATE private.dawah_settings SET automation_enabled = true, publishing_mode = 'approval', updated_at = now() WHERE id = 1;

UPDATE public.autopost_slots SET enabled = true, updated_at = now();

SELECT cron.alter_job(job_id := jobid, active := true) FROM cron.job WHERE jobname IN ('dawah-publisher-quran-0545','dawah-publisher-bukhari-0900','dawah-publisher-muslim-1345','dawah-publisher-quran-1645','dawah-publisher-tirmidhi-1815','dawah-publisher-quran-2045');

UPDATE private.dawah_content_queue SET status='pending_approval', reviewed_by=NULL, reviewed_at=NULL, review_method=NULL, error_message='Source update required: use Tafhimul Quran as the primary translation and London Academy as the second translation comment; regenerate the photocard before approving.', updated_at=now() WHERE id IN ('4dcb495c-ecec-4861-b977-d9899a4e9bf9','bcaf5f27-6e81-40ad-96c0-1779ec5d3a26','a4be9751-7934-4bc4-bf6e-675f85021488') AND status IN ('approved','scheduled');