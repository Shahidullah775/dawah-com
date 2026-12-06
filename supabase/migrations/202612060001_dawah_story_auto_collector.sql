-- Automatic Islamic story source collection (staging only).
-- No publishing, scheduling, card generation, or approval is performed here.

create table if not exists public.dawah_story_sources (
  id uuid primary key default gen_random_uuid(),
  source_type text not null check (source_type in ('book', 'blog', 'rss', 'atom')),
  source_name text not null,
  author_name text,
  book_title text,
  feed_url text,
  canonical_domain text,
  rights_basis text not null default 'unknown'
    check (rights_basis in ('public_domain', 'cc_by', 'cc_by_sa', 'permission_granted', 'unknown')),
  rights_evidence text,
  rights_verified boolean not null default false,
  enabled boolean not null default false,
  last_collected_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint story_source_rights_evidence_required
    check (not rights_verified or (rights_basis <> 'unknown' and nullif(trim(rights_evidence), '') is not null)),
  constraint story_feed_url_https
    check (feed_url is null or feed_url ~ '^https://')
);

create table if not exists public.dawah_story_candidates (
  id uuid primary key default gen_random_uuid(),
  source_id uuid not null references public.dawah_story_sources(id) on delete restrict,
  source_item_id text not null,
  source_url text not null,
  title text not null,
  author_name text,
  book_title text,
  excerpt text,
  full_text text,
  rights_basis text not null default 'unknown'
    check (rights_basis in ('public_domain', 'cc_by', 'cc_by_sa', 'permission_granted', 'unknown')),
  rights_verified boolean not null default false,
  content_sha256 text,
  review_status text not null default 'pending_rights_review'
    check (review_status in ('pending_rights_review', 'pending_editor_review', 'approved', 'rejected')),
  collected_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_id, source_item_id),
  constraint story_candidate_full_text_rights
    check (full_text is null or (rights_verified and rights_basis in ('public_domain', 'cc_by', 'cc_by_sa', 'permission_granted'))),
  constraint story_candidate_approval_requires_rights
    check (review_status not in ('approved') or (rights_verified and author_name is not null and book_title is not null))
);

create index if not exists dawah_story_candidates_review_idx
  on public.dawah_story_candidates (review_status, collected_at desc);
create index if not exists dawah_story_candidates_source_idx
  on public.dawah_story_candidates (source_id, collected_at desc);

alter table public.dawah_story_sources enable row level security;
alter table public.dawah_story_candidates enable row level security;

-- No anon/authenticated policies or grants: source management and collection
-- are performed only by trusted server-side admin/collector credentials.
revoke all on public.dawah_story_sources from anon, authenticated;
revoke all on public.dawah_story_candidates from anon, authenticated;
