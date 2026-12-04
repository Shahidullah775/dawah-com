alter table public.dawah_story_library
  add column if not exists visual_reviewed_at timestamptz,
  add column if not exists visual_review_note text;

comment on column public.dawah_story_library.visual_reviewed_at is 'Timestamp of the latest manual or automated visual review decision.';
comment on column public.dawah_story_library.visual_review_note is 'Short audit note describing why a story photo card was approved or rejected.';