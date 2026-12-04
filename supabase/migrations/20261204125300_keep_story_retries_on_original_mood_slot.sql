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
      if new.story_slot_time is null then
        candidate := null;
      else
        candidate := ((now() at time zone 'Asia/Dhaka')::date + new.story_slot_time::time)
          at time zone 'Asia/Dhaka';
        if candidate <= now() then candidate := candidate + interval '1 day'; end if;
        while exists (
          select 1 from public.dawah_story_library s
          where s.id <> new.id
            and s.scheduled_at = candidate
            and s.publish_status in ('scheduled','claimed')
        ) loop
          candidate := candidate + interval '1 day';
        end loop;
      end if;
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
-- The deployed story worker, card lookup, and image collector sources are kept under supabase/functions/.

-- Keep the comment completion handler in the story-aware worker; comment automation is unchanged.
