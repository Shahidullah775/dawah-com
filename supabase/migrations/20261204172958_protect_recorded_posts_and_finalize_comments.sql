CREATE OR REPLACE FUNCTION private.dawah_release_content_claim(p_queue_id uuid, p_claim_token uuid, p_error text, p_outcome text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  q private.dawah_content_queue%rowtype;
  v_run record;
  v_now timestamptz := pg_catalog.now();
  v_msg text;
  v_clean boolean;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'service role required';
  end if;
  if p_outcome is not null and p_outcome not in ('not_attempted', 'failed_definitive', 'ambiguous') then
    raise exception 'invalid outcome';
  end if;

  select * into q from private.dawah_content_queue
  where id = p_queue_id and worker_claim_token = p_claim_token and status in ('approved', 'scheduled')
  for update;
  if not found then
    return false;
  end if;

  select * into v_run from private.dawah_slot_runs
  where queue_id = p_queue_id and claim_token = p_claim_token and status in ('claimed', 'post_recorded')
  for update;

  v_msg := pg_catalog.left(coalesce(p_error, 'Publishing attempt failed'), 1000);

  if q.external_post_id is not null then
    update private.dawah_content_queue
    set worker_claim_token = null, worker_claimed_at = null,
        error_message = 'Facebook post ID is already recorded; publication must finish through the existing comment queue. ' || v_msg,
        updated_at = v_now
    where id = q.id;
    if v_run.id is not null then
      update private.dawah_slot_runs
      set status = 'post_recorded', error = v_msg, completed_at = null, updated_at = v_now
      where id = v_run.id;
    end if;
    return true;
  end if;

  v_clean := coalesce(p_outcome, '') in ('not_attempted', 'failed_definitive')
             or (p_outcome is null and v_run.id is not null and v_run.card_url_issued_at is null);

  if v_clean then
    update private.dawah_content_queue
    set worker_claim_token = null, worker_claimed_at = null, error_message = v_msg, updated_at = v_now
    where id = q.id;
    if v_run.id is not null then
      update private.dawah_slot_runs
      set status = 'released', error = v_msg, completed_at = v_now, updated_at = v_now
      where id = v_run.id;
    end if;
  else
    update private.dawah_content_queue
    set status = 'needs_reconciliation', worker_claim_token = null, worker_claimed_at = null,
        error_message = pg_catalog.left('Release after the card URL was issued without a recorded Facebook post ID: publish outcome unknown. Check the Page before resolving. ' || v_msg, 1000),
        updated_at = v_now
    where id = q.id;
    if v_run.id is not null then
      update private.dawah_slot_runs
      set status = 'needs_reconciliation', error = v_msg, completed_at = v_now, updated_at = v_now
      where id = v_run.id;
    end if;
    insert into private.dawah_reconciliation_log (queue_id, slot_run_id, event, detail, actor)
    values (q.id, v_run.id, 'quarantined_release_after_card_url', v_msg, 'system');
  end if;
  return true;
end;
$function$
;

CREATE OR REPLACE FUNCTION private.dawah_sweep_stale_claims()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_run record;
  v_now timestamptz := pg_catalog.now();
  v_quarantined integer := 0;
  v_released integer := 0;
  v_awaiting integer := 0;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' and session_user not in ('postgres', 'supabase_admin') then
    raise exception 'service role required';
  end if;

  for r in
    select id, worker_claim_token, external_post_id
    from private.dawah_content_queue
    where worker_claim_token is not null
      and worker_claimed_at < v_now - interval '15 minutes'
      and status in ('approved', 'scheduled')
    for update skip locked
  loop
    select * into v_run
    from private.dawah_slot_runs
    where queue_id = r.id and claim_token = r.worker_claim_token and status in ('claimed', 'post_recorded')
    for update;

    if r.external_post_id is not null then
      update private.dawah_content_queue
      set worker_claim_token = null, worker_claimed_at = null,
          error_message = 'Facebook post ID is recorded; awaiting required comment completion and final publication confirmation. Do not republish.',
          updated_at = v_now
      where id = r.id;
      if v_run.id is not null then
        update private.dawah_slot_runs
        set status = 'post_recorded',
            error = 'Facebook post ID is recorded; preserve the post_recorded state until comment completion finalizes publication.',
            completed_at = null, updated_at = v_now
        where id = v_run.id;
      end if;
      v_awaiting := v_awaiting + 1;
    elsif v_run.id is not null and v_run.card_url_issued_at is null then
      update private.dawah_content_queue
      set worker_claim_token = null, worker_claimed_at = null,
          error_message = 'Claim expired before the card URL was issued; safe to retry.',
          updated_at = v_now
      where id = r.id;
      update private.dawah_slot_runs
      set status = 'released', error = 'claim expired before the card URL was issued',
          completed_at = v_now, updated_at = v_now
      where id = v_run.id;
      v_released := v_released + 1;
    else
      update private.dawah_content_queue
      set status = 'needs_reconciliation', worker_claim_token = null, worker_claimed_at = null,
          error_message = 'Claim expired after the card URL was issued without a recorded Facebook post ID: publish outcome unknown. Check the Page before resolving.',
          updated_at = v_now
      where id = r.id;
      if v_run.id is not null then
        update private.dawah_slot_runs
        set status = 'needs_reconciliation', error = 'claim expired after card URL was issued; outcome unknown',
            completed_at = v_now, updated_at = v_now
        where id = v_run.id;
      end if;
      insert into private.dawah_reconciliation_log (queue_id, slot_run_id, event, detail, actor)
      values (r.id, v_run.id, 'quarantined_claim_expired', 'Claim expired after the card URL was issued; no Facebook post ID was recorded.', 'system');
      v_quarantined := v_quarantined + 1;
    end if;
  end loop;

  return pg_catalog.jsonb_build_object('quarantined', v_quarantined, 'released', v_released, 'awaiting_confirm', v_awaiting);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.dawah_worker_claim_comment_job()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  j record;
  v_run record;
  v_q private.dawah_content_queue%rowtype;
  v_required integer;
  v_posted integer;
  v_result jsonb;
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then raise exception 'service role required'; end if;
  if not exists(select 1 from private.dawah_settings where automation_enabled=true) then
    return jsonb_build_object('status','paused');
  end if;

  -- Recover recorded Facebook posts only after every required comment is confirmed.
  for v_run in
    select r.id, r.queue_id, r.slot_id, r.facebook_post_id
    from private.dawah_slot_runs r
    join private.dawah_content_queue q on q.id = r.queue_id
    where r.status in ('released', 'post_recorded')
      and r.facebook_post_id is not null
      and q.external_post_id = r.facebook_post_id
      and q.status in ('approved', 'scheduled')
    order by r.updated_at
    limit 20
    for update of r skip locked
  loop
    select * into v_q
    from private.dawah_content_queue
    where id = v_run.queue_id
    for update;
    if not found then
      continue;
    end if;

    v_required := case when v_q.content_type = 'quran' then 5 else 2 end;
    select count(*) into v_posted
    from private.dawah_comment_jobs
    where queue_id = v_run.queue_id
      and comment_number between 1 and v_required
      and status = 'posted'
      and nullif(pg_catalog.btrim(coalesce(external_comment_id, '')), '') is not null;

    if v_posted >= v_required then
      update private.dawah_slot_runs
      set status = 'post_recorded', completed_at = null, updated_at = now()
      where id = v_run.id and status in ('released', 'post_recorded');

      begin
        v_result := private.dawah_confirm_publish_core(
          v_run.queue_id, v_run.slot_id, v_run.facebook_post_id
        );
        if coalesce((v_result ->> 'success')::boolean, false) is not true
           or v_result ->> 'status' <> 'published' then
          update private.dawah_slot_runs
          set status = 'needs_reconciliation',
              last_reason = 'Deferred publication finalization did not return published: ' ||
                coalesce(v_result ->> 'reason', v_result ->> 'status', 'unknown result'),
              updated_at = now()
          where id = v_run.id;
          insert into private.dawah_reconciliation_log(
            queue_id, slot_run_id, event, facebook_post_id, detail, actor
          ) values (
            v_run.queue_id, v_run.id, 'deferred_publish_finalize_reconciliation',
            v_run.facebook_post_id,
            coalesce(v_result ->> 'reason', v_result ->> 'status', 'unknown result'),
            'system'
          );
        end if;
      exception when others then
        update private.dawah_slot_runs
        set status = 'needs_reconciliation',
            last_reason = 'Deferred publication finalization failed: ' || sqlerrm,
            updated_at = now()
        where id = v_run.id;
        insert into private.dawah_reconciliation_log(
          queue_id, slot_run_id, event, facebook_post_id, detail, actor
        ) values (
          v_run.queue_id, v_run.id, 'deferred_publish_finalize_error',
          v_run.facebook_post_id, sqlerrm, 'system'
        );
      end;
    end if;
  end loop;

  update private.dawah_story_comment_jobs
    set status='failed',last_error=coalesce(nullif(last_error,''),'Maximum comment attempts reached'),
        locked_until=null,updated_at=now()
    where status in ('pending','processing') and attempts>=5
      and external_comment_id is null and (status='pending' or locked_until<now());
  select * into j from private.dawah_story_comment_jobs
    where ((status='pending' and due_at<=now()) or (status='processing' and locked_until<now()))
      and (external_comment_id is not null or attempts<5)
    order by due_at,id limit 1 for update skip locked;
  if found then
    if nullif(btrim(coalesce(j.external_comment_id,'')),'') is not null then
      update private.dawah_story_comment_jobs set status='posted',locked_until=null,updated_at=now() where id=j.id;
      return jsonb_build_object('status','already_posted','job_id',j.id,'external_comment_id',j.external_comment_id);
    end if;
    update private.dawah_story_comment_jobs set status='processing',attempts=attempts+1,
      locked_until=now()+interval '10 minutes',updated_at=now() where id=j.id;
    return jsonb_build_object('status','claimed','job_id',j.id,'facebook_post_id',j.facebook_post_id,
      'comment_number',j.comment_number,'comment_text',j.comment_text,'attempts',j.attempts+1);
  end if;
  return private.dawah_claim_comment_job();
end;
$function$
;
