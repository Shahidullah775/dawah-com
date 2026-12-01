
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS arabic_source_verified boolean NOT NULL DEFAULT false;
ALTER TABLE private.dawah_content_queue ADD COLUMN IF NOT EXISTS arabic_source_evidence_url text;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS arabic_source_verified boolean NOT NULL DEFAULT false;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS arabic_source_evidence_url text;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS source_rights_verified boolean NOT NULL DEFAULT false;
ALTER TABLE public.dawah_public_content ADD COLUMN IF NOT EXISTS rights_evidence_url text;
ALTER TABLE private.dawah_photocards ADD COLUMN IF NOT EXISTS approval_method text NOT NULL DEFAULT 'human'
  CHECK (approval_method IN ('human','automated_gate'));

CREATE UNIQUE INDEX IF NOT EXISTS dawah_photocards_active_content_hash_uidx
ON private.dawah_photocards(content_id,content_hash)
WHERE status IN ('approved','scheduled','published');

UPDATE public.dawah_public_content p
SET arabic_source_verified=q.arabic_source_verified,
    arabic_source_evidence_url=q.arabic_source_evidence_url,
    source_rights_verified=q.source_rights_verified,
    rights_evidence_url=q.rights_evidence_url
FROM private.dawah_content_queue q
WHERE p.source_name=q.source_name AND p.sequence_no=q.sequence_no AND p.content_type=q.content_type;

REVOKE ALL ON FUNCTION public.dawah_auto_card_pending(integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.dawah_auto_card_commit(uuid,text,text,text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dawah_auto_card_pending(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.dawah_auto_card_commit(uuid,text,text,text,jsonb) TO service_role;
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
      commentary, reference_text, card_text, status, created_by,
      tafsir_ibn_kathir, tafhimul_quran, explanation_one, explanation_two,
      source_links, translation_source, arabic_source
    ) values (
      p_payload->>'content_type', trim(p_payload->>'source_name'),
      (p_payload->>'sequence_no')::integer, p_payload->>'arabic_text',
      p_payload->>'bengali_translation', nullif(p_payload->>'footnotes',''),
      coalesce((p_payload->>'source_rights_verified')::boolean,false), nullif(p_payload->>'rights_evidence_url',''),
      coalesce((p_payload->>'arabic_source_verified')::boolean,false), nullif(p_payload->>'arabic_source_evidence_url',''),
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
      arabic_source_verified = case when p_payload ? 'arabic_source_verified' then coalesce((p_payload->>'arabic_source_verified')::boolean,false) else arabic_source_verified end,
      arabic_source_evidence_url = case when p_payload ? 'arabic_source_evidence_url' then nullif(p_payload->>'arabic_source_evidence_url','') else arabic_source_evidence_url end,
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
    if v_row.arabic_source_verified IS NOT TRUE OR nullif(trim(v_row.arabic_source_evidence_url),'') IS NULL THEN
      raise exception 'Arabic source verification and evidence URL are required before approval' using errcode='42501';
    end if;
    if p_action='approve' AND v_row.content_type='hadith' AND
       (v_row.source_rights_verified IS NOT TRUE OR nullif(trim(v_row.rights_evidence_url),'') IS NULL) THEN
      raise exception 'Hadith source rights must be verified and evidence URL supplied before approval' using errcode='42501';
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
    if v_row.arabic_source_verified IS NOT TRUE OR nullif(trim(v_row.arabic_source_evidence_url),'') IS NULL THEN
      raise exception 'Arabic source verification and evidence URL are required before scheduling' using errcode='42501';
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
    content_type, source_name, sequence_no, arabic_text, bengali_translation,
    footnotes, translation_source, arabic_source, source_links,
    arabic_source_verified, arabic_source_evidence_url, source_rights_verified, rights_evidence_url,
    commentary, reference_text, card_text, is_published, published_at
  )
  VALUES (
    q.content_type, q.source_name, q.sequence_no, q.arabic_text, q.bengali_translation,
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

CREATE OR REPLACE FUNCTION public.dawah_queue_dashboard(p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  v_role text;
  v_result jsonb;
begin
  select role into v_role from private.dawah_staff_roles where user_id = p_actor;
  if v_role not in ('admin','moderator') then
    raise exception 'staff access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(to_jsonb(q) order by q.created_at desc)
      from (
        select id, content_type, source_name, sequence_no, arabic_text,
               bengali_translation, footnotes, commentary, reference_text, card_text,
               status, created_by, reviewed_by, reviewed_at, scheduled_at,
               source_rights_verified, rights_evidence_url,
               arabic_source_verified, arabic_source_evidence_url,
               published_at, external_post_id, error_message, created_at, updated_at,
               tafsir_ibn_kathir, tafhimul_quran, explanation_one, explanation_two,
               source_links, translation_source, arabic_source
        from private.dawah_content_queue
        order by created_at desc
        limit 100
      ) q
    ), '[]'::jsonb),
    'counts', jsonb_build_object(
      'draft', (select count(*) from private.dawah_content_queue where status='draft'),
      'pending_approval', (select count(*) from private.dawah_content_queue where status='pending_approval'),
      'approved', (select count(*) from private.dawah_content_queue where status='approved'),
      'scheduled', (select count(*) from private.dawah_content_queue where status='scheduled'),
      'published', (select count(*) from private.dawah_content_queue where status='published'),
      'failed', (select count(*) from private.dawah_content_queue where status='failed')
    ),
    'slots', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.schedule_time)
      from public.autopost_slots s
    ), '[]'::jsonb),
    'recent_logs', coalesce((
      select jsonb_agg(to_jsonb(l) order by l.created_at desc)
      from (
        select id, slot_id, sequence_no, reference, status, error, created_at
        from public.autopost_log
        order by created_at desc
        limit 20
      ) l
    ), '[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.dawah_card_content_get(p_actor uuid, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  q private.dawah_content_queue%rowtype;
begin
  perform private.dawah_card_assert_staff(p_actor);
  select * into q from private.dawah_content_queue where id = p_id;
  if not found then
    raise exception 'content not found' using errcode = 'P0002';
  end if;
  return pg_catalog.jsonb_build_object(
    'id', q.id, 'content_type', q.content_type, 'source_name', q.source_name,
    'sequence_no', q.sequence_no, 'arabic_text', q.arabic_text,
    'bengali_translation', q.bengali_translation, 'footnotes', q.footnotes,
    'translation_source', q.translation_source, 'arabic_source', q.arabic_source,
    'source_rights_verified', q.source_rights_verified, 'rights_evidence_url', q.rights_evidence_url,
    'arabic_source_verified', q.arabic_source_verified, 'arabic_source_evidence_url', q.arabic_source_evidence_url,
    'commentary', q.commentary,
    'card_text', q.card_text, 'reference_text', q.reference_text, 'status', q.status,
    'arabic_source', q.arabic_source, 'translation_source', q.translation_source,
    'content_hash', private.dawah_card_content_hash(q)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION private.dawah_card_content_hash(q private.dawah_content_queue)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  select pg_catalog.md5(
    coalesce(q.arabic_text, '') || '|' || coalesce(q.bengali_translation, '') || '|' ||
    coalesce(q.footnotes, '') || '|' || coalesce(q.commentary, '') || '|' ||
    coalesce(q.arabic_source_verified::text, '') || '|' || coalesce(q.arabic_source_evidence_url, '') || '|' ||
    coalesce(q.card_text, '') || '|' ||
    coalesce(q.reference_text, '') || '|' || coalesce(q.arabic_source, '') || '|' ||
    coalesce(q.translation_source, '')
  );
$function$;

CREATE OR REPLACE FUNCTION public.dawah_auto_card_pending(p_limit integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', q.id,
    'sequence_no', q.sequence_no,
    'bengali', q.bengali_translation,
    'footnotes', q.footnotes,
    'reference', q.reference_text,
    'hash', private.dawah_card_content_hash(q)
  ) ORDER BY q.sequence_no), '[]'::jsonb)
  FROM (
    SELECT q0.*
    FROM private.dawah_content_queue q0
    WHERE q0.status = 'approved'
      AND q0.content_type = 'quran'
      AND q0.source_name = 'Quran'
      AND q0.reviewed_by IS NOT NULL
      AND q0.reviewed_at IS NOT NULL
      AND q0.arabic_source_verified IS TRUE
      AND nullif(pg_catalog.btrim(q0.arabic_source_evidence_url),'') IS NOT NULL
      AND nullif(q0.bengali_translation,'') IS NOT NULL
      AND nullif(q0.reference_text,'') IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM private.dawah_photocards c
        WHERE c.content_id = q0.id
          AND c.status IN ('approved','scheduled','published')
          AND c.content_hash = private.dawah_card_content_hash(q0)
      )
    ORDER BY q0.sequence_no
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
  SELECT * INTO v_q
  FROM private.dawah_content_queue
  WHERE id = p_content_id
  FOR UPDATE;
  IF NOT FOUND OR v_q.status <> 'approved' OR v_q.content_type <> 'quran' OR v_q.source_name <> 'Quran'
     OR v_q.reviewed_by IS NULL OR v_q.reviewed_at IS NULL
     OR v_q.arabic_source_verified IS NOT TRUE
     OR nullif(pg_catalog.btrim(v_q.arabic_source_evidence_url),'') IS NULL THEN
    RAISE EXCEPTION 'content is not human-reviewed and source-verified' USING errcode='22023';
  END IF;

  IF private.dawah_card_content_hash(v_q) IS DISTINCT FROM p_expected_hash THEN
    RAISE EXCEPTION 'source changed during rendering' USING errcode='22023';
  END IF;

  IF coalesce(p_gate->>'ok','') <> 'true'
     OR coalesce(p_gate->>'font_loaded','') <> 'true'
     OR coalesce(p_gate->>'text_nonempty','') <> 'true'
     OR coalesce(p_gate->>'ref_nonempty','') <> 'true'
     OR coalesce(p_gate->>'no_arabic','') <> 'true'
     OR coalesce(p_gate->>'text_exact','') <> 'true'
     OR coalesce(p_gate->>'footnote_markers_preserved','') <> 'true'
     OR coalesce(p_gate->>'no_truncation','') <> 'true'
     OR coalesce((p_gate->>'font_px')::integer,0) < 34
     OR coalesce((p_gate->>'lines')::integer,0) < 1 THEN
    RAISE EXCEPTION 'rendering quality gate did not pass' USING errcode='22023';
  END IF;

  IF p_png_path IS NULL OR p_jpg_path IS NULL
     OR p_png_path NOT LIKE 'cards/' || p_content_id::text || '/%.png'
     OR p_jpg_path NOT LIKE 'cards/' || p_content_id::text || '/%.jpg'
     OR p_png_path LIKE '%..%' OR p_jpg_path LIKE '%..%' THEN
    RAISE EXCEPTION 'invalid export paths' USING errcode='22023';
  END IF;

  SELECT o.name, (o.metadata->>'size')::bigint AS object_size, o.metadata->>'mimetype' AS mime
  INTO v_png
  FROM storage.objects o
  WHERE o.bucket_id='dawah-cards' AND o.name=p_png_path
  LIMIT 1;
  IF NOT FOUND OR coalesce(v_png.object_size,0) <= 0 OR v_png.mime <> 'image/png' THEN
    RAISE EXCEPTION 'PNG export missing or invalid in storage' USING errcode='22023';
  END IF;

  SELECT o.name, (o.metadata->>'size')::bigint AS object_size, o.metadata->>'mimetype' AS mime
  INTO v_jpg
  FROM storage.objects o
  WHERE o.bucket_id='dawah-cards' AND o.name=p_jpg_path
  LIMIT 1;
  IF NOT FOUND OR coalesce(v_jpg.object_size,0) <= 0 OR v_jpg.mime <> 'image/jpeg' THEN
    RAISE EXCEPTION 'JPEG export missing or invalid in storage' USING errcode='22023';
  END IF;

  SELECT * INTO v_card
  FROM private.dawah_photocards
  WHERE content_id=p_content_id AND content_hash=p_expected_hash
    AND status IN ('approved','scheduled','published')
  ORDER BY updated_at DESC
  LIMIT 1
  FOR UPDATE;
  IF FOUND THEN
    RETURN pg_catalog.jsonb_build_object('card_id',v_card.id,'already_committed',true);
  END IF;

  INSERT INTO private.dawah_photocards(
    content_id,status,template,size_key,layout,png_path,jpg_path,content_hash,
    approved_by,approved_at,approval_method,attempts
  ) VALUES (
    p_content_id,'approved','auto-bengali','square',
    pg_catalog.jsonb_build_object('auto',true,'approval_method','automated_gate','gate',p_gate),
    p_png_path,p_jpg_path,private.dawah_card_content_hash(v_q),
    NULL,pg_catalog.now(),'automated_gate',0
  ) RETURNING * INTO v_card;

  INSERT INTO private.dawah_moderator_activity(actor_user_id,content_id,action,details)
  VALUES (
    NULL,p_content_id,'approve',
    pg_catalog.jsonb_build_object('area','photocard','card_id',v_card.id,'auto',true,'approval_method','automated_gate','gate',p_gate)
  );

  RETURN pg_catalog.jsonb_build_object('card_id',v_card.id,'approval_method','automated_gate');
END;
$function$;

CREATE OR REPLACE FUNCTION private.dawah_validate_card(p_queue_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  q private.dawah_content_queue%rowtype;
  c private.dawah_photocards%rowtype;
  v_hash text;
  v_prefix text;
  v_obj record;
BEGIN
  SELECT * INTO q FROM private.dawah_content_queue WHERE id=p_queue_id;
  IF NOT FOUND THEN RETURN pg_catalog.jsonb_build_object('valid',false,'reason','content_not_found'); END IF;

  SELECT * INTO c FROM private.dawah_photocards
  WHERE content_id=p_queue_id AND status='approved'
  ORDER BY approved_at DESC NULLS LAST,updated_at DESC LIMIT 1;
  IF NOT FOUND THEN
    IF EXISTS(SELECT 1 FROM private.dawah_photocards WHERE content_id=p_queue_id) THEN
      RETURN pg_catalog.jsonb_build_object('valid',false,'reason','card_not_approved');
    END IF;
    RETURN pg_catalog.jsonb_build_object('valid',false,'reason','no_card');
  END IF;

  v_hash:=private.dawah_card_content_hash(q);
  v_prefix:='cards/'||q.id::text||'/';

  IF c.approved_at IS NULL OR c.approval_method NOT IN ('human','automated_gate')
     OR (c.approval_method='human' AND c.approved_by IS NULL)
     OR (c.approval_method='automated_gate' AND c.approved_by IS NOT NULL) THEN
    RETURN pg_catalog.jsonb_build_object('valid',false,'reason','approval_evidence_missing');
  END IF;
  IF c.png_path IS NULL OR c.jpg_path IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('valid',false,'reason','export_files_missing');
  END IF;
  IF pg_catalog.left(c.png_path,pg_catalog.length(v_prefix))<>v_prefix
     OR pg_catalog.left(c.jpg_path,pg_catalog.length(v_prefix))<>v_prefix
     OR c.png_path LIKE '%..%' OR c.jpg_path LIKE '%..%' THEN
    RETURN pg_catalog.jsonb_build_object('valid',false,'reason','path_content_mismatch');
  END IF;
  IF c.content_hash IS NULL OR c.content_hash<>v_hash THEN
    RETURN pg_catalog.jsonb_build_object('valid',false,'reason','hash_mismatch');
  END IF;

  SELECT o.name AS obj_name,(o.metadata->>'size')::bigint AS obj_size,o.metadata->>'mimetype' AS obj_mime
  INTO v_obj FROM storage.objects o
  WHERE o.bucket_id='dawah-cards' AND o.name=c.png_path LIMIT 1;
  IF NOT FOUND THEN RETURN pg_catalog.jsonb_build_object('valid',false,'reason','png_missing_in_storage'); END IF;
  IF coalesce(v_obj.obj_size,0)<=0 THEN RETURN pg_catalog.jsonb_build_object('valid',false,'reason','png_empty'); END IF;
  IF v_obj.obj_mime IS NOT NULL AND v_obj.obj_mime<>'image/png' THEN
    RETURN pg_catalog.jsonb_build_object('valid',false,'reason','png_wrong_mime');
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'valid',true,'reason','ok','card_id',c.id,'card_hash',v_hash,
    'png_path',c.png_path,'jpg_path',c.jpg_path,'size_key',c.size_key,
    'approved_at',c.approved_at,'approval_method',c.approval_method
  );
END;
$function$;