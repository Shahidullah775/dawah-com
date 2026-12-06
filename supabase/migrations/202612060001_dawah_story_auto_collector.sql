-- Automatic Islamic story source collection.
-- Candidates are machine-classified; this does not imply editorial or legal certainty.
-- Full text is retained only for item-level rights evidence explicitly verified at source onboarding.

create table if not exists public.dawah_story_sources (
  id uuid primary key default gen_random_uuid(),
  source_type text not null check (source_type in ('book', 'blog', 'rss', 'atom')),
  source_name text not null,
  author_name text,
  book_title text,
  feed_url text,
  canonical_domain text,
  language_code text,
  rights_basis text not null default 'unknown'
    check (rights_basis in ('public_domain', 'cc_by', 'cc_by_sa', 'permission_granted', 'unknown')),
  rights_evidence text,
  rights_evidence_url text,
  rights_verified boolean not null default false,
  enabled boolean not null default false,
  last_collected_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint story_source_rights_evidence_required check (
    not rights_verified or (
      rights_basis <> 'unknown'
      and nullif(trim(rights_evidence), '') is not null
      and coalesce(rights_evidence_url ~ '^https://', false)
    )
  ),
  constraint story_feed_url_https check (feed_url is null or feed_url ~ '^https://'),
  constraint story_source_domain_required check (
    feed_url is null or nullif(trim(canonical_domain), '') is not null
  )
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
  rights_evidence_url text,
  content_sha256 text,
  review_status text not null default 'rights_blocked'
    check (review_status in ('auto_eligible_for_ingestion', 'rights_blocked', 'needs_source_metadata', 'auto_rejected', 'duplicate')),
  auto_decision_note text,
  collected_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_id, source_item_id),
  constraint story_candidate_full_text_rights check (
    full_text is null or (
      rights_verified
      and rights_basis in ('public_domain', 'cc_by', 'cc_by_sa', 'permission_granted')
      and coalesce(rights_evidence_url ~ '^https://', false)
    )
  )
);

create index if not exists dawah_story_candidates_review_idx
  on public.dawah_story_candidates (review_status, collected_at desc);
create index if not exists dawah_story_candidates_source_idx
  on public.dawah_story_candidates (source_id, collected_at desc);
create index if not exists dawah_story_candidates_hash_idx
  on public.dawah_story_candidates (content_sha256) where content_sha256 is not null;

alter table public.dawah_story_sources enable row level security;
alter table public.dawah_story_candidates enable row level security;
revoke all on public.dawah_story_sources from anon, authenticated;
revoke all on public.dawah_story_candidates from anon, authenticated;

-- Preserve author/book attribution as structured data for the Facebook first comment.
alter table public.dawah_story_library
  add column if not exists author_name text,
  add column if not exists book_title text;

create or replace function public.dawah_enqueue_story_attribution_comment(
  p_story_id uuid,
  p_facebook_post_id text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  s record;
  v_comment text;
  v_inserted integer := 0;
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then
    raise exception 'service role required';
  end if;

  select id, facebook_post_id, source_verified, author_name, book_title,
         card_image_source_url, card_image_license, card_image_attribution, publish_status
    into s
    from public.dawah_story_library
   where id = p_story_id;

  if not found
     or s.publish_status <> 'published'
     or s.facebook_post_id <> p_facebook_post_id
     or s.source_verified is not true
     or nullif(btrim(coalesce(s.card_image_source_url,'')), '') is null
     or nullif(btrim(coalesce(s.card_image_license,'')), '') is null
     or nullif(btrim(coalesce(s.card_image_attribution,'')), '') is null then
    raise exception 'published_story_with_verified_source_and_image_rights_required';
  end if;

  -- Legacy posts without structured author/book metadata are safely skipped;
  -- they must not break confirmation of a Facebook post already created.
  if nullif(btrim(coalesce(s.author_name,'')), '') is null
     or nullif(btrim(coalesce(s.book_title,'')), '') is null then
    return jsonb_build_object('success', true, 'queued', 0, 'skipped', 'author_book_metadata_missing');
  end if;

  -- User requirement: the first comment contains ONLY author and book title.
  v_comment := '📚 লেখক: ' || btrim(s.author_name)
    || E'\n' || '📖 বই: ' || btrim(s.book_title);

  insert into private.dawah_story_comment_jobs(story_id, facebook_post_id, comment_text)
  values (s.id, s.facebook_post_id, v_comment)
  on conflict (story_id, comment_number) do nothing;

  get diagnostics v_inserted = row_count;
  return jsonb_build_object('success', true, 'queued', v_inserted);
end;
$function$;
