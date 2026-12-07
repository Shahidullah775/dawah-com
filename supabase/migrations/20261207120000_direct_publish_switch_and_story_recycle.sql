-- Already applied to production via MCP (direct_publish_switch + story recycle). Recorded here for the repository.
-- 1) direct_publish_enabled switch; slot and comment crons route through private.dawah_fire_slot / dawah_fire_comments.
--    Default false = unchanged behaviour (Make webhook). true = dawah-direct-publisher Edge Function (no Make credits).
alter table private.dawah_settings add column if not exists direct_publish_enabled boolean not null default false;

create or replace function private.dawah_fire_slot(p_slot text)
returns void language plpgsql security definer set search_path = '' as $f$
declare v_direct boolean;
begin
  select direct_publish_enabled into v_direct from private.dawah_settings where id = 1;
  if coalesce(v_direct, false) then
    perform net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'dawah_project_url') || '/functions/v1/dawah-direct-publisher',
      headers := jsonb_build_object('Content-Type','application/json',
        'apikey',(select decrypted_secret from vault.decrypted_secrets where name = 'dawah_publishable_key'),
        'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'dawah_publishable_key'),
        'x-dawah-cron-token',(select decrypted_secret from vault.decrypted_secrets where name = 'dawah_hadith_cron_token')),
      body := jsonb_build_object('slot_id', p_slot),
      timeout_milliseconds := 60000);
  else
    perform net.http_post(
      url := 'https://hook.eu1.make.com/0wdx24tvd6iioqkun7aguh32hxmu22sj',
      headers := jsonb_build_object('Content-Type','application/json'),
      body := jsonb_build_object('slot_id', p_slot, 'dry_run', false),
      timeout_milliseconds := 15000);
  end if;
end $f$;

create or replace function private.dawah_fire_comments()
returns void language plpgsql security definer set search_path = '' as $f$
declare v_direct boolean;
begin
  select direct_publish_enabled into v_direct from private.dawah_settings where id = 1;
  if not exists (select 1 from private.dawah_settings where automation_enabled = true) then return; end if;
  if not (exists (select 1 from private.dawah_comment_jobs where status='pending' and due_at<=now())
          or exists (select 1 from private.dawah_story_comment_jobs where status='pending' and due_at<=now())) then return; end if;
  if coalesce(v_direct, false) then
    perform net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'dawah_project_url') || '/functions/v1/dawah-direct-publisher',
      headers := jsonb_build_object('Content-Type','application/json',
        'apikey',(select decrypted_secret from vault.decrypted_secrets where name = 'dawah_publishable_key'),
        'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'dawah_publishable_key'),
        'x-dawah-cron-token',(select decrypted_secret from vault.decrypted_secrets where name = 'dawah_hadith_cron_token')),
      body := '{"kind":"comments","max":5}'::jsonb,
      timeout_milliseconds := 90000);
  else
    perform net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'dawah_comment_dispatcher_webhook_url'),
      headers := '{"Content-Type":"application/json"}'::jsonb, body := '{}'::jsonb);
  end if;
end $f$;

revoke all on function private.dawah_fire_slot(text) from public, anon, authenticated;
revoke all on function private.dawah_fire_comments() from public, anon, authenticated;

-- 2) Story recycling: when a slot's future queue is empty, re-schedule the oldest story published >= 7 days ago.
create or replace function private.dawah_story_recycle()
returns integer language plpgsql security definer set search_path = '' as $f$
declare
  v_slot text; v_ts timestamptz; v_id uuid; v_n int := 0; v_local timestamp;
  v_slots text[] := array['00:00','07:00','11:00','15:15','17:30','19:30','22:30'];
begin
  foreach v_slot in array v_slots loop
    if exists (select 1 from public.dawah_story_library s where s.story_slot_time = v_slot
               and s.publish_status in ('scheduled','claimed') and s.scheduled_at > now() - interval '30 minutes') then continue; end if;
    v_local := (now() at time zone 'Asia/Dhaka')::date + v_slot::time;
    v_ts := v_local at time zone 'Asia/Dhaka';
    if v_ts < now() + interval '45 minutes' then v_ts := v_ts + interval '1 day'; end if;
    select s.id into v_id from public.dawah_story_library s
     where s.publish_status = 'published' and s.source_verified is true and s.card_status = 'ready'
       and s.story_card_path is not null and s.visual_review_status = 'approved'
       and s.published_at < now() - interval '7 days'
     order by s.published_at asc limit 1 for update skip locked;
    if v_id is null then continue; end if;
    update public.dawah_story_library set publish_status = 'scheduled', review_status = 'approved', scheduled_at = v_ts,
           story_slot_time = v_slot, facebook_post_id = null, publish_error = null, story_publish_claim_token = null, updated_at = now()
     where id = v_id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $f$;
revoke all on function private.dawah_story_recycle() from public, anon, authenticated;
-- cron: select cron.schedule('dawah-story-recycle','5 * * * *','select private.dawah_story_recycle();');
