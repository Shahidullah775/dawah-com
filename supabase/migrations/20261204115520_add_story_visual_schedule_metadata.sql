alter table public.dawah_story_library
  add column if not exists story_slot_time text,
  add column if not exists story_schedule_day integer,
  add column if not exists image_mood text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_story_slot_time_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_story_slot_time_check
      check (story_slot_time is null or story_slot_time in ('00:00','07:00','11:00','15:15','17:30','19:30','22:30'));
  end if;
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_image_mood_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_image_mood_check
      check (image_mood is null or image_mood in ('night','day','dusk'));
  end if;
end $$;

comment on column public.dawah_story_library.story_slot_time is 'Planned daily story publishing slot in Asia/Dhaka local time; does not imply approval or publication.';
comment on column public.dawah_story_library.story_schedule_day is 'Sequential day number in the 30-story rotation; 1-based.';
comment on column public.dawah_story_library.image_mood is 'Desired photo mood derived from the assigned story slot: night, day, or dusk.';

update public.dawah_story_library
set
  story_schedule_day = ((story_no - 1) / 7) + 1,
  story_slot_time = case ((story_no - 1) % 7)
    when 0 then '00:00'
    when 1 then '07:00'
    when 2 then '11:00'
    when 3 then '15:15'
    when 4 then '17:30'
    when 5 then '19:30'
    else '22:30'
  end,
  image_mood = case ((story_no - 1) % 7)
    when 0 then 'night'
    when 1 then 'day'
    when 2 then 'day'
    when 3 then 'day'
    when 4 then 'dusk'
    when 5 then 'night'
    else 'night'
  end,
  updated_at = now()
where story_no between 1 and 30;