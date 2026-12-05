-- Photo content intelligence: image selection diagnostics + usage history.
-- SAFE / ADDITIVE: only adds nullable columns and one new private table. No data is changed or deleted.
-- NOT applied automatically by the feature branch; the collector feature-detects these columns and keeps
-- working with the original columns until this migration is applied by the owner.

alter table public.dawah_story_library
  add column if not exists image_content_category text,
  add column if not exists image_selection_score integer,
  add column if not exists image_selection_log jsonb,
  add column if not exists card_image_dhash text,
  add column if not exists card_image_provider text,
  add column if not exists card_template text;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'dawah_story_library_image_category_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_image_category_check
      check (image_content_category is null or image_content_category in
        ('quran','hadith','historical_story','moral_story','educational','reminder'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'dawah_story_library_card_image_dhash_check') then
    alter table public.dawah_story_library add constraint dawah_story_library_card_image_dhash_check
      check (card_image_dhash is null or card_image_dhash ~ '^[0-9a-f]{16}$');
  end if;
end $$;

comment on column public.dawah_story_library.image_selection_log is
  'Diagnostics of the automatic photo selection (candidates considered, top scores, reject reasons). No secrets.';
comment on column public.dawah_story_library.card_image_dhash is '64-bit perceptual difference hash (hex) used to catch near-identical photos behind different URLs.';

create index if not exists dawah_story_library_card_image_dhash_idx
  on public.dawah_story_library (card_image_dhash) where card_image_dhash is not null;

-- Append-only usage history by category and time (kept even if a story card is later replaced).
create table if not exists public.dawah_image_usage_log (
  id bigint generated always as identity primary key,
  used_at timestamptz not null default now(),
  content_category text not null,
  story_id uuid references public.dawah_story_library(id) on delete set null,
  canonical_key text not null,
  source_url text,
  sha256 text,
  dhash text,
  license text,
  creator text,
  selection_score integer,
  template text
);
alter table public.dawah_image_usage_log enable row level security;
revoke all on public.dawah_image_usage_log from anon, authenticated;
create index if not exists dawah_image_usage_log_used_at_idx on public.dawah_image_usage_log (used_at desc);
create index if not exists dawah_image_usage_log_key_idx on public.dawah_image_usage_log (canonical_key);
comment on table public.dawah_image_usage_log is 'Private image usage history (service_role only; RLS enabled, no policies).';
