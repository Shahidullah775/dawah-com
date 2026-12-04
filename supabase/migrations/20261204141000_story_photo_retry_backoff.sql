alter table public.dawah_story_library
  add column if not exists card_attempt_count integer not null default 0,
  add column if not exists card_next_retry_at timestamptz;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_card_attempt_count_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_card_attempt_count_check
      check (card_attempt_count >= 0);
  end if;
end $$;

update public.dawah_story_library
set card_next_retry_at = now()
where card_status in ('not_started','failed')
  and card_next_retry_at is null;

create index if not exists dawah_story_library_card_retry_idx
  on public.dawah_story_library (card_status, card_next_retry_at, story_no)
  where card_status in ('not_started','failed');

comment on column public.dawah_story_library.card_attempt_count is 'Number of licensed photo collection attempts; after five failures the collector stops retrying automatically.';
comment on column public.dawah_story_library.card_next_retry_at is 'Next eligible retry time for a failed story photo collection.';