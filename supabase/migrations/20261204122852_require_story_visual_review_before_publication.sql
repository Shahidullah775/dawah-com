alter table public.dawah_story_library
  add column if not exists visual_review_status text not null default 'pending';

do $$
begin
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_visual_review_status_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_visual_review_status_check
      check (visual_review_status in ('pending','approved','rejected'));
  end if;
end $$;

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
     and new.visual_review_status = 'approved'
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
before insert or update of review_status, source_verified, card_status, story_card_path, visual_review_status, publish_status
on public.dawah_story_library
for each row execute function private.dawah_story_publish_gate();

comment on column public.dawah_story_library.visual_review_status is 'Human review of the story-matched background/card visual; only approved visuals may enter the Facebook publish queue.';