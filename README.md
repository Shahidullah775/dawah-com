# Dawah

বাংলাভাষী পাঠকদের জন্য কোরআন, হাদিস, অনুবাদ, ব্যাখ্যা এবং প্রকাশনা আর্কাইভ।

## Live site

- Current live legacy website: https://dawah-com.vercel.app/
- Current legacy admin: https://dawah-com.vercel.app/admin.html
- Current Git-connected site: https://dawah-com-source.vercel.app/ (Vercel reports a READY production deployment on `main`; verify the alias after each production release)
- New admin after deployment: https://dawah-com-source.vercel.app/admin.html
- New Quran page: https://dawah-com-source.vercel.app/quran.html
- New Hadith page: https://dawah-com-source.vercel.app/hadith.html
- New photo cards: https://dawah-com-source.vercel.app/cards.html
- New sources and licenses: https://dawah-com-source.vercel.app/sources.html
- New archive: https://dawah-com-source.vercel.app/archive.html

The `dawah-com-source` Vercel project has the `dawah-com-source.vercel.app` domain attached and a READY production deployment on `main` (latest checked 2026-12-05). The separate legacy `dawah-com` project and any custom-domain routing should be treated independently; do not migrate or detach domains without verifying ownership and DNS.

## Stack

- Static HTML, CSS and browser JavaScript
- Supabase Auth, Postgres, Storage and Edge Functions
- Vercel hosting
- Make.com Scheduled Publisher and Comment Dispatcher
- GitHub Actions: JavaScript tests, Playwright card-render smoke test and Deno Edge Function type-checks

## Content integrity

- Quran Arabic: pinned Tanzil Quran Text, Uthmani 1.1, CC BY 3.0. The exact source file is SHA-256 verified and stored privately. Bismillah is displayed as a separate line where the Tanzil source includes it with the first ayah; the complete original source line is retained.
- Quran Bengali: QuranEnc, Dr. Abu Bakr Muhammad Zakaria, `bengali_zakaria`, version `1.1.1`. Preserve wording, footnote markers and leading verse numbers; do not strip, paraphrase or truncate.
- Hadith: imported Arabic/Bengali editions remain candidates until dataset-level rights, translator attribution, numbering alignment and scholar/editorial review are documented. No Hadith record is approved for publication.
- Public pages show only records with `is_published = true`.
- Quran stream slots share a single sequence counter; Hadith collections have independent counters.
- Sequence counters advance only after a confirmed post and required comment IDs are recorded.

See [CONTENT-SOURCES.md](CONTENT-SOURCES.md) and the public [sources page](https://dawah-com-source.vercel.app/sources.html).

## Automation status

The Make Scheduled Publisher scenario (`8765714`) and Comment Dispatcher scenario (`8766765`) are active and have a healthy Facebook Pages connection. The Publisher has a guarded photocard route: it publishes only when an approved, source-current card has a signed image URL; if the card is unavailable, it releases the queue claim instead of publishing text-only content.

Supabase `private.dawah_settings.automation_enabled` is currently **true** (checked 2026-12-05). The Scheduled Publisher (`8765714`) and Comment Queue Dispatcher (`8766765`) are active; the separate Story Publisher (`8980319`) remains inactive to avoid duplicate publishing paths. The Make scenarios use webhook triggers, so their `nextExec` timestamps are not a reliable daily schedule indicator. Verify the Supabase cron schedule and worker gates before changing any schedule or publishing state. A successful Make run is not proof of a Facebook post: confirm the database publication record and external post ID. Two Quran records remain in `needs_reconciliation`; do not retry or repost them until the existing Facebook posts are verified.

One legacy text-only post for Quran sequence 3 was created on 2026-11-24 after the old card lookup returned `has_card=false`. Its post ID and Make execution evidence are recorded in a `needs_reconciliation` slot run. The sequence is blocked from retry until an owner reviews that existing post. Do not replay it.

Daily target schedule (Asia/Dhaka): Quran 05:45, 16:45 and 20:45; Bukhari 09:00; Muslim 13:45; Tirmidhi 18:15. Hadith publication status must be read from the current queue rather than this historical note; as of 2026-12-05 the queue contains three Hadith records marked `published` and one `approved` record. Do not infer that all imported Hadith data is publishable: check per-record source-rights and editorial evidence before each claim.

Current operational safeguards / follow-up:
1. Reconcile the two Quran records currently marked `needs_reconciliation` against their existing Facebook posts; never retry/repost them while unresolved.
2. Verify current Quran translation, footnote and reference evidence for each item before approval.
3. Verify Hadith rights, translator and numbering evidence per record; never treat imported data as globally publishable.
4. Verify deployed Edge Function versions against the Git source before changing worker behavior.
5. Run a no-publish end-to-end test of cards, signed URLs, claim/release, comment dispatch and retry recovery after material code changes.
6. Obtain explicit owner approval before any live Facebook test post or change to publishing schedules.

See [FACEBOOK-AUTOMATION.md](FACEBOOK-AUTOMATION.md).

## Development

This is a static website. Serve the repository root with any static HTTP server, or import the repository into Vercel and set the framework preset to **Other** with no build command and the repository root as the output directory.

The public browser client uses the Supabase publishable/anon key. This key is designed to be public; database access must remain protected by Row Level Security. Never commit a Supabase service-role key, Facebook Page access token, worker secret, webhook secret, passwords or other credentials.

## Pinned Tanzil source import

The production database already contains the verified Uthmani 1.1 source archive and 6,236 verse references. To import it into a fresh/rebuilt project, apply the Supabase migrations, then run:

```sh
node scripts/import-tanzil.mjs
```

The process requires `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` as environment variables. The script downloads the pinned source, verifies its SHA-256 and calls the service-role-only `dawah_tanzil_import` RPC. Do not create a `.env` file, paste credentials into chat, or commit secrets.

## Database migration ledger note

The connected production database changes were applied directly through SQL and then captured as migration files in this branch. The Supabase remote migration ledger has not yet been reconciled with the new 20261203... files. Before running `supabase db push` from a local checkout, reconcile the migration history with the actual production schema; do not reset or blindly repair the production database. The new indexes, grants and function definitions are idempotent, and the legacy-content reconciliation migration becomes a no-op once its rows are verified.

## Security

See [SECURITY.md](SECURITY.md). Report exposed secrets immediately and rotate them; do not place secrets in issues or commits.

## Admin content editor and photo cards

The Admin Panel saves Arabic and Bengali text, reference, Tafhim-ul-Quran, Tafsir Ibn Kathir, additional source notes, external tafsir URLs, translation provenance and Arabic source/version.

The AI Photo Card Studio is a separate optional design tool: AI may create a background only; religious text remains database-sourced and read-only. The scheduled Quran auto-card pipeline is deterministic and does not use AI or paid image generation. It renders a white 1080×1080 card with the Dawah mark, Bismillah when present, full Arabic verse, full Bengali translation, footnote markers, Tanzil copyright/version/license credit, reference and verified production hostname. If text cannot fit, card creation is blocked rather than truncating the text.
