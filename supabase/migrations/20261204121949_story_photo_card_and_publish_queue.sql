alter table public.dawah_story_library
  add column if not exists story_card_path text,
  add column if not exists story_card_sha256 text,
  add column if not exists story_publish_claim_token uuid,
  add column if not exists story_publish_claimed_at timestamptz;

create index if not exists dawah_story_ready_publish_idx
  on public.dawah_story_library (publish_status, scheduled_at, story_slot_time)
  where publish_status in ('scheduled','claimed');

create or replace function private.dawah_next_story_slot(p_after timestamptz)
returns timestamptz
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  d integer;
  t time;
  candidate timestamptz;
  chosen timestamptz;
  slot_times time[] := array['00:00'::time,'07:00'::time,'11:00'::time,'15:15'::time,'17:30'::time,'19:30'::time,'22:30'::time];
begin
  for d in 0..30 loop
    foreach t in array slot_times loop
      candidate := ((p_after at time zone 'Asia/Dhaka')::date + d + t) at time zone 'Asia/Dhaka';
      if candidate > p_after and not exists (
        select 1 from public.dawah_story_library s
        where s.scheduled_at = candidate
          and s.publish_status in ('scheduled','claimed')
      ) then
        if chosen is null or candidate < chosen then chosen := candidate; end if;
      end if;
    end loop;
    if chosen is not null then return chosen; end if;
  end loop;
  return null;
end;
$$;

create or replace function private.dawah_story_publish_gate()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  candidate timestamptz;
begin
  if new.review_status = 'approved'
     and new.source_verified = true
     and new.card_status = 'ready'
     and new.story_card_path is not null
     and new.publish_status = 'not_scheduled' then
    candidate := new.scheduled_at;
    if candidate is null or candidate <= now()
       or exists (
         select 1 from public.dawah_story_library s
         where s.id <> new.id
           and s.scheduled_at = candidate
           and s.publish_status in ('scheduled','claimed')
       ) then
      candidate := private.dawah_next_story_slot(now());
    end if;
    if candidate is not null then
      new.scheduled_at := candidate;
      new.publish_status := 'scheduled';
      new.publish_error := null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists dawah_story_publish_gate on public.dawah_story_library;
create trigger dawah_story_publish_gate
before insert or update of review_status, source_verified, card_status, story_card_path, publish_status
on public.dawah_story_library
for each row execute function private.dawah_story_publish_gate();

revoke all on function private.dawah_next_story_slot(timestamptz) from public, anon, authenticated;
revoke all on function private.dawah_story_publish_gate() from public, anon, authenticated;

update public.dawah_story_library
set scheduled_at = (
  (current_date + 1 + (story_schedule_day - 1) + story_slot_time::time)
  at time zone 'Asia/Dhaka'
),
updated_at = now()
where story_no between 1 and 30
  and story_schedule_day is not null
  and story_slot_time is not null;