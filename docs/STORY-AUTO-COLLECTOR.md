# Dawah.com Islamic Story Auto-Collector

## Scope
This collector discovers story entries from explicitly registered HTTPS RSS/Atom feeds and stages candidates. It does not publish, schedule, create/approve cards, or write to the Quran/Hadith publishing queue.

## Rights and verbatim-text policy
- Exact feed text is stored in `full_text` only when the source is enabled and its rights basis is one of `public_domain`, `cc_by`, `cc_by_sa`, or `permission_granted`, with a non-empty evidence note.
- Unknown or unverified rights sources contribute only title, author/book metadata and a short excerpt (maximum 400 characters) for identification/review. They do not contribute a full-text copy.
- A populated rights field is not itself evidence. An administrator must verify the license/permission and record its evidence before enabling full-text collection.
- No AI generation, rewriting, tafsir generation, or Quran/Hadith text generation is part of this collector.
- Collection never means editorial approval. Candidates start in `pending_rights_review` or `pending_editor_review`; approval is a separate human action.
- Duplicate source items are ignored by the unique source/item key.

## Database
Migration: `supabase/migrations/202612060001_dawah_story_auto_collector.sql`

- `dawah_story_sources`: source registry (books/blogs/feeds), author/book metadata, rights basis/evidence and enable flag. All sources default disabled.
- `dawah_story_candidates`: collected metadata, short excerpt, rights-gated full text, content hash and review state.
- Both tables have RLS enabled and no anon/authenticated grants or policies.

## Collector
Edge Function: `dawah-story-auto-collector`
- POST only; requires `x-story-collector-secret`.
- Requires server-side `SUPABASE_SERVICE_ROLE_KEY` and `STORY_COLLECTOR_SECRET`.
- HTTPS only; rejects redirects, credentials, localhost, local domains, literal IPs and nonstandard ports.
- Limits each run to 10 sources, 20 entries per feed, 1.5 MB per feed and 12 seconds per request.
- Returns a report and explicitly states `publication_performed: false`.

## Scheduling and activation
This PR intentionally does not deploy the function, create/enable a cron job, add secrets, enable Make scenarios, or activate publishing. After review and merge, an administrator must configure the two server-side secrets, register and verify feed sources, run a manual staging-only test, and only then decide whether to schedule collection. Keep all publishing approval gates unchanged.

## Source registration
Register only sources with an identifiable author and, where applicable, book title. Book sources without a machine-readable feed are catalogued for manual ingestion; this first collector version only auto-fetches RSS/Atom feed URLs. Never crawl a book scan or bypass a site's access controls.
