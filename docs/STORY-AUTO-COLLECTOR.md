# Dawah.com Islamic Story Auto-Collector

## Automatic workflow and current boundary
The collector reads explicitly registered HTTPS RSS/Atom feeds, deduplicates items, and assigns a machine decision without asking for per-story approval:
- `auto_eligible_for_ingestion`: registered rights evidence, author, book title, extractable text, and basic length checks passed.
- `rights_blocked`: item/source rights evidence is missing, unknown, or not in the allowlist. No full text is retained.
- `needs_source_metadata`: author or book title is missing.
- `auto_rejected`: no usable full story text or below the minimum text threshold.
- `duplicate`: exact content hash already exists.

These are automated workflow labels, not legal opinions or proof that a story is religiously sound. A rights source must be explicitly onboarded with an item-level evidence URL and a verified rights basis. The collector never infers copyright status from author death dates, search results, a scan, attribution, or an AI guess. Public-domain status of an original work does not clear a modern translation or edition.

**Important integration boundary:** eligible candidates are staged in `dawah_story_candidates`; this first implementation does not yet transform arbitrary feed entries into fully structured, card-ready `dawah_story_library` records or publish them. The live library requires fields and safeguards beyond an RSS title/body (story/lesson/card copy, licensed image/card assets, source verification and publication state). Do not mark a candidate published merely because collection succeeded. The next ingestion stage must map structured Bengali story content and source attribution, and the existing card pipeline must complete before the live publisher can claim it.

## Rights policy
- Full text is stored only when source onboarding has `rights_verified=true`, an allowlisted basis (`public_domain`, `cc_by`, `cc_by_sa`, or `permission_granted`), a non-empty evidence note, and an HTTPS evidence URL.
- Unknown/unclear rights sources retain metadata and a short excerpt only.
- Contemporary works (including Arif Azad and modern Urdu/Persian/Arabic writers/translations) remain blocked until documented permission or a suitable item-level open licence is recorded.
- A historical source's original text does not automatically clear a modern translation, edition, commentary, or image.
- No Quran/Hadith generation, tafsir generation, or religious quotation alteration is performed by this collector.

## Database
Migration: `supabase/migrations/202612060001_dawah_story_auto_collector.sql`
- `dawah_story_sources`: source registry, canonical domain, author/book metadata and rights evidence. Sources default disabled.
- `dawah_story_candidates`: deduplicated feed items and automatic decision states.
- `dawah_story_library.author_name` and `book_title`: structured attribution fields for the required Facebook first comment.
- The story attribution comment function queues only:
  `📚 লেখক: [author]`
  `📖 বই: [book]`
  It skips legacy posts with no structured author/book values rather than breaking post confirmation.

Both candidate/source tables have RLS enabled and no anon/authenticated grants or policies.

## Collector
Edge Function: `dawah-story-auto-collector`
- POST only; requires `x-story-collector-secret`.
- Requires server-side `SUPABASE_SERVICE_ROLE_KEY` and `STORY_COLLECTOR_SECRET`.
- HTTPS only; feed host must match its registered canonical domain; redirects, credentials, localhost, local domains, literal IPs and nonstandard ports are rejected.
- Limits each run to 10 sources, 20 entries per feed, 1.5 MB per feed and 12 seconds per request.
- Uses content SHA-256 for exact duplicate detection.
- Returns `publication_performed: false`.

Host allowlisting and URL checks reduce SSRF exposure, but the Edge Function does not independently pin DNS resolution or prevent DNS rebinding. Only onboard trusted feed domains; do not register user-submitted arbitrary URLs.

## Activation and deployment
This pull request updates source code only. It does not apply the migration, deploy the Edge Function, set secrets, enable feeds, schedule collection, enable Make scenarios, or publish a Facebook post. Run Deno tests, review/apply the migration, deploy the function, configure secrets, and add only verified sources before activation. Keep the existing production publishing schedules unchanged until the library-ingestion stage and full end-to-end tests are complete.

## Source catalogue
The author catalogue is a discovery index, not a permission list. Modern books/translations remain metadata-only unless reuse permission is documented. Classical public-domain candidates must be checked edition-by-edition and translation-by-translation before enabling full-text collection.
