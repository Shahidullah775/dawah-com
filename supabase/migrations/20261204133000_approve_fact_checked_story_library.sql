alter table public.dawah_story_library
  add column if not exists review_method text,
  add column if not exists reviewed_at timestamptz;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_review_method_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_review_method_check
      check (review_method is null or review_method in ('human','automated_source_verified'));
  end if;
end $$;

comment on column public.dawah_story_library.review_method is 'Audit trail for editorial approval: human or automated_source_verified.';
comment on column public.dawah_story_library.reviewed_at is 'Timestamp of the latest content approval decision.';

update public.dawah_story_library
set review_status = 'approved',
    review_method = 'automated_source_verified',
    reviewed_at = now(),
    source_verified = true,
    updated_at = now()
where story_no between 1 and 30
  and source_verified = true
  and review_status = 'fact_checked';