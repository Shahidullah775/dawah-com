alter table public.dawah_story_library
  add column if not exists image_search_query text,
  add column if not exists card_image_path text,
  add column if not exists card_image_source_url text,
  add column if not exists card_image_license text,
  add column if not exists card_image_attribution text,
  add column if not exists card_image_sha256 text,
  add column if not exists card_generated_at timestamptz,
  add column if not exists card_status text not null default 'not_started',
  add column if not exists facebook_caption_bn text,
  add column if not exists facebook_post_id text,
  add column if not exists publish_status text not null default 'not_scheduled',
  add column if not exists publish_error text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_card_status_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_card_status_check
      check (card_status in ('not_started','queued','generating','ready','failed'));
  end if;
  if not exists (select 1 from pg_constraint where conname='dawah_story_library_publish_status_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_publish_status_check
      check (publish_status in ('not_scheduled','scheduled','claimed','published','failed','needs_reconciliation'));
  end if;
end $$;

create index if not exists dawah_story_library_card_queue_idx
  on public.dawah_story_library (card_status, review_status, story_no);
create index if not exists dawah_story_library_publish_queue_idx
  on public.dawah_story_library (publish_status, scheduled_at, story_no);

comment on column public.dawah_story_library.card_image_source_url is 'Original Wikimedia Commons or other approved source page for the story background photo.';
comment on column public.dawah_story_library.card_image_license is 'Machine-checked reusable license and license URL for the story background photo.';
comment on column public.dawah_story_library.card_image_attribution is 'Creator/source attribution required by the photo license.';