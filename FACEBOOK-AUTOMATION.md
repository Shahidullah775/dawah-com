> ## Latest production audit — 2026-12-04 (supersedes stale status below)
>
> **Live state:** Vercel `dawah-com-source` production deployment is READY on main commit `693993fd2635560a0a3ee52fa908b6c4200b68c7`; production alias `https://dawah-com-source.vercel.app/` is attached and verified. Supabase project `hcanzohgtnzhchjnwfdw` is ACTIVE_HEALTHY. GitHub main JavaScript CI and Auto photo cards workflow passed.
>
> **Automation is ON for rights-cleared, approved queue items.** `private.dawah_settings.automation_enabled=true`, `publishing_mode=approval`, timezone `Asia/Dhaka`. Scheduled Publisher and Comment Queue Dispatcher Make scenarios are active and the Facebook connection is healthy. Six publisher cron slots remain configured. The comment dispatcher cron is active.
>
> **Queue:** 5 rows `published`; 2 `needs_reconciliation`; 2 `approved`; 6,232 `pending_approval`. Rights evidence is recorded for 6,234 QuranEnc Bengali Zakaria v1.1.1 rows and 4 HadithBD rows. Three Quran rows remain unverified: Tafhimul Al-Fatiha 4 (already published), Tafhimul Al-Kahf 18:10 (next sequence, pending), and the legacy text-only Al-Fatiha 3 post (reconciliation; actual caption/version evidence incomplete).
>
> **Source permissions:** QuranEnc explicitly permits verbatim republication of Bengali Zakaria v1.1.1 under its listed conditions; source, translator and version are included, and renderer tests preserve the translation/footnotes. HadithBD's official notice allows copy-paste for dawah use including Facebook, YouTube, blogs and articles; attribution is encouraged. Current HadithBD posts cite the source and preserve the translation text. The earlier claim that HadithBD requires written permission for Facebook was incorrect and is withdrawn. Official evidence URLs are recorded in the queue and public-content rows. Tafhimul Quran redistribution rights have not been verified; no new Tafhimul item will be auto-approved.
>
> **Scheduled readiness:** Bukhari sequence 2 and Tirmidhi sequence 2 have approved cards, valid content hashes, verified HadithBD source evidence and `automated_source_verified` queue approval. The next Tirmidhi attempt is scheduled for **18:15 BST today**; the next Bukhari attempt is **09:00 BST tomorrow**. These are scheduled attempts, not yet completed posts. The Quran stream's next item is sequence 5 (Al-Kahf 18:10, currently Tafhimul); it remains pending and will not publish. The Muslim slot has no approved queue item.
>
> **Hadith import remains paused:** the Quran collector is off because Quran staging is complete. The Hadith collector cron is off because its current importer stages Fawazahmed0/hadith-api Arabic/Bengali records with translator attribution unavailable and dataset-level redistribution rights not independently verified; its own code requires human review. Do not enable it for auto-publication until those rights and translation provenance are resolved.
>
> **Facebook post records:** 3 posts were marked `published` on 2026-12-04 (Quran sequence 4, Bukhari 1, Tirmidhi 1). A fourth post ID was created on 2026-12-04 for Quran sequence 6,237, but confirmation failed; it is quarantined as `needs_reconciliation`. The earlier sequence-3 text-only fallback also has a recorded Facebook post ID and is quarantined as `needs_reconciliation`. There are 7 distinct Facebook post IDs across 5 published rows and 2 reconciliation rows. Never retry or repost either reconciliation row.
>
> - Sequence 1 QuranEnc post: `1474802262379886_122096079273564645`.
> - Sequence 2 QuranEnc post: `1474802262379886_122096354007564645`.
> - Sequence 3 legacy text-only post (reconciliation): `1474802262379886_122096498295564645`.
> - Sequence 4 Tafhimul Quran post: `1474802262379886_122104303767564645`.
> - Bukhari 1 HadithBD post: `1474802262379886_122104310613564645`.
> - Tirmidhi 1 HadithBD post: `1474802262379886_122104311057564645`.
> - Quran sequence 6,237 post (reconciliation): `1474802262379886_122104337637564645`.
>
> **Comments:** 14 comment jobs are recorded as posted; 2 comment jobs for the sequence-6,237 post are held as failed; there are no pending comment jobs. The Comment Queue Dispatcher is active for future eligible posts.
>
> **Safeguards applied in Supabase:**
> - `20261204082542_dawah_translation_rights_publication_gate`: blocks approval/scheduling/publication, worker claims, approved card commits and pending comments unless source rights are verified and an evidence URL is present.
> - `20261204083008_reconcile_legacy_text_only_post`: recovered the sequence-3 Facebook ID from Make evidence without reposting.
> - `20261204083555_auto_card_exact_next_sequence`: card generation now targets only the exact next sequence, not later items beyond a blocked sequence.
> - `20261204083655_record_known_source_rights_evidence`: recorded official reuse-policy evidence for QuranEnc v1.1.1 and HadithBD.
>
> **Card automation:** GitHub Actions run `47290705374` completed successfully; credential preflight passed and it generated three private cards (Quran sequence 5, Bukhari sequence 2, Tirmidhi sequence 2). The two Hadith cards are approved and hash-valid. The Tafhimul Quran sequence-5 card remains unusable for publishing until its source rights are resolved or the translation is replaced. Auto-card pending currently returns an empty list because the exact next Quran item is blocked and the Hadith next-sequence cards already exist.
>
> **Remaining owner decision to reach the full six-post schedule:** may the pending Al-Kahf 18:10 item switch from Tafhimul Quran to the licensed QuranEnc Bengali Zakaria v1.1.1 translation, while keeping Tafhimul/Ibn Kathir references in the comments, or do you have redistribution permission for Tafhimul? The Muslim/Hadith pipeline also needs a source with verified dataset rights and translator attribution before it can fill that slot automatically.
>
> **Outstanding non-blocking security warnings:** Supabase leaked-password protection remains disabled; `pg_net` remains in the public schema. Do not move `pg_net` without a tested cron migration. The 27 RLS-enabled/no-policy INFO findings are on private/internal or backup tables and should remain closed to anon/authenticated access.
>
> **Preservation:** Do not edit the existing Photocard Studio, `cards.html`, Renderer UI or design system as part of this rights-gate work. Do not delete existing Facebook posts, queue rows, card assets or reconciliation records.

---

# Dawah Facebook Automation — Current Implementation and Launch Gate

Last verified: 2026-12-03  
Target production project: `dawah-com-source` (Git-connected to this repository)  
Current live legacy hostname: https://dawah-com.vercel.app  
Target hostname after merge and production deployment: https://dawah-com-source.vercel.app  
GitHub: https://github.com/Shahidullah775/dawah-com

## Live infrastructure

- Supabase project: `hcanzohgtnzhchjnwfdw`.
- Vercel audit: the Git-connected `dawah-com-source` project currently has preview deployments only; its project domain has no production alias yet. The separate legacy `dawah-com` project has the existing production alias `dawah-com.vercel.app` and is not the Git-connected target. Merge and verify the new project's production deployment before treating `dawah-com-source.vercel.app` as live.
- Make Scheduled Publisher: scenario `8765714`, active. It claims an approved queue item, fetches the approved photocard URL, publishes through Facebook Pages `CreatePostWithPhotos`, records the real post ID, and confirms publication. The no-card branch releases the claim.
- Make Comment Dispatcher: scenario `8766765`, active. It claims due comment jobs, creates Facebook Page comments, and records the actual comment IDs. The Make scenario now has error handlers: a Facebook comment-creation failure records a retry through the worker (10-minute backoff, max five attempts), while a failed confirmation replays the same returned Facebook comment ID through the idempotent finish operation. The retry path recognizes previously recorded comment IDs to avoid duplicate comments. A network timeout after Facebook creates a comment but before returning its ID remains an inherently ambiguous case; the attempt cap stops repeated retries and leaves it for manual reconciliation rather than retrying forever.
- Facebook Page connection used by Make: connection `13348261`, status `ok`; Page ID `1474802262379886`.
- Supabase Edge Functions for the worker, admin API, card lookup and public cards are deployed. The source-preserving caption and Bismillah-aware changes are in the current GitHub implementation branch and must pass CI and be deployed before launch.
- Supabase Storage bucket `dawah-cards` exists and is private; PNG/JPEG uploads are allowed. Cards are shared through short-lived signed URLs.
- The Make Publisher scenario's Facebook module is configured and connected. No new Facebook connection is currently required.
- Publisher error handlers pass `outcome=ambiguous` to the worker if Facebook post creation or post-ID recording fails after a card URL was issued. The database then quarantines the queue item as `needs_reconciliation` instead of automatically retrying and risking a duplicate post.

## Launch is intentionally paused

Supabase `private.dawah_settings.automation_enabled=false`; publishing mode is `approval`; timezone is `Asia/Dhaka`. Do not turn this on automatically. It is the final live-publishing switch.

The publisher worker returns `paused` while this setting is false. A Make execution marked “success” can therefore mean only that the authenticated worker call completed; it does not mean a Facebook post was published.

### Current queue and source state

- Quran source staging: 6,236 verses.
- Quran queue: 6,233 pending human approval, 2 previously published, 1 failed.
- The next Quran slot sequence is 3. The failed sequence-3 record contains a Facebook post ID only in its error text, while `external_post_id` is null. Do not retry or skip it until the existing Facebook Page post is independently checked and the row is reconciled.
- Quran sequences 1 and 2 are already marked published and have recorded Facebook post IDs. Their public website rows were corrected to the pinned Tanzil Arabic text and per-ayah evidence links without changing the Bengali translation or footnotes. The already-published Facebook posts were not edited; verify them separately before making any Page edits, and never repost these sequences.
  - Sequence 1 post ID: `1474802262379886_122096079273564645`.
  - Sequence 2 post ID: `1474802262379886_122096354007564645`.
  - Sequence 3 legacy post ID (reconciliation required): `1474802262379886_122096498295564645`.
- The full Tanzil Uthmani 1.1 source is pinned and SHA-verified. All 6,236 staging records have the Tanzil Arabic source and per-ayah evidence link; 6,233 pending Quran queue records have the same verified source metadata.
- Bengali translation, footnotes and reference still require human editorial review. Automated Arabic source verification is not the same as editorial approval.
- Hadith staging currently contains candidate Arabic/Bengali editions from the Fawaz Ahmed Hadith API. Dataset-level rights, translator attribution and exact numbering alignment are not independently verified. Zero Hadith records are approved. Hadith publishing must remain blocked.

## Daily publishing schedule — Asia/Dhaka

| Stream | Local time |
|---|---:|
| Quran shared sequence | 05:45 |
| Sahih al-Bukhari | 09:00 |
| Sahih Muslim | 13:45 |
| Quran shared sequence | 16:45 |
| Jami at-Tirmidhi | 18:15 |
| Quran shared sequence | 20:45 |

The corresponding Supabase cron jobs are active. The comment dispatcher cron checks due jobs every minute, but the global automation switch currently prevents live posting.

## Quran source and card rules

- Arabic source: Tanzil Quran Text, Uthmani 1.1; CC BY 3.0; Copyright (C) 2007-2026 Tanzil Project.
- Pinned SHA-256: `ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af`.
- The complete Tanzil source file and copyright block are stored privately in Supabase. Each verse has an official per-ayah Tanzil deep link (`https://tanzil.net/#<sura>:<ayah>`).
- The original Tanzil line is preserved in `tanzil_arabic_text`. The Bismillah is displayed as a separate line for surahs 2–8 and 10–114; the verse-only text is in `arabic_text`. The combined displayed text preserves the source words and order.
- Bengali translation: QuranEnc, Dr. Abu Bakr Muhammad Zakaria, version 1.1.1. Preserve every footnote marker and leading verse number. Never strip, paraphrase or truncate source text for a card or Facebook caption.
- One selected ayah per card. White 1080×1080 card, DAWAH wordmark at top, Bismillah (when present), complete Arabic verse, complete Bengali translation, Tanzil copyright/version/license credit, reference, and the current production hostname.
- The deterministic renderer uses Chromium/Playwright and no AI or paid generation API. It blocks export if Arabic/Bengali text does not fit or if footnote/source gates fail.
- **Current blocker (2026-12-03):** the scheduled GitHub Actions workflow `Auto photo cards` fails at `pending` with HTTP 401 `unauthorized`. Its `DAWAH_CARD_AUTO_SECRET` GitHub Actions secret does not match the Supabase Edge Function secret (or one side is missing/shorter than 24 characters). The secret is never printed. Set the same fresh random value (at least 32 characters) in GitHub repository Actions secrets and Supabase Edge Function secrets, then run `workflow_dispatch` and verify it gets past `pending`. Do not reuse the Facebook/worker secret.
- Card storage is private. The publisher receives a short-lived signed image URL only for an approved card whose content hash still matches the queue item. The card helper also requires the active claim token and records `card_url_issued_at` before returning the URL.
- Facebook caption preserves the Bengali text and footnote markers, includes the exact reference and source attribution. Separate comment jobs carry the Arabic source, footnotes/translation source, Tafhim-ul-Quran, Ibn Kathir, and the Tanzil copyright/license notice.

## Hadith publication rules

- Separate sequential streams: Sahih al-Bukhari, Sahih Muslim and Jami at-Tirmidhi.
- No Hadith may be approved or published until the exact Arabic source, collection numbering, Bengali translator attribution, dataset-level redistribution rights and scholar/editorial review are evidenced.
- Do not treat a repository-level Unlicense as proof that every underlying Hadith dataset is freely redistributable.
- Do not infer Bengali/Arabic alignment from matching numeric IDs.

## Important database safeguards

- `dawah_queue_mutate` now loads the target row before approve/schedule checks. Rejection remains possible even when source verification is missing.
- Quran approval/scheduling/publication requires the pinned Tanzil version and SHA-256, a per-ayah evidence URL and human review.
- Hadith approval/scheduling/publication requires source-rights verification and a rights-evidence URL, as well as human review.
- Editing the Arabic text invalidates its source-verification flag and evidence URL.
- The publisher claim function only claims human-reviewed, source-verified content.
- The card content hash includes the Bismillah segment and Tanzil source metadata; a changed source invalidates an old card.
- The confirmation transaction inserts Bismillah and source provenance into public content and enqueues the required separate comments. Sequence advancement occurs only after all required comment IDs are recorded and confirmation succeeds.
- Private queue, import-control and staff tables remain inaccessible to anon/authenticated users. Do not loosen RLS to make the browser work.
- Never expose or commit the Supabase service-role key, worker secret, Facebook access token or webhook secret.

## Card automation secret — owner setup

The card generator uses a dedicated secret named `DAWAH_CARD_AUTO_SECRET`. It must be the exact same high-entropy value in both places:

1. GitHub repository `Shahidullah775/dawah-com` → Settings → Secrets and variables → Actions → New repository secret → name `DAWAH_CARD_AUTO_SECRET`.
2. Supabase project `hcanzohgtnzhchjnwfdw` → Project Settings → Edge Functions → Secrets → add/update `DAWAH_CARD_AUTO_SECRET`.

Generate a fresh random value of at least 32 characters in a password manager or local password generator, and paste it directly into both dashboards. Do not paste it into ChatGPT, a GitHub issue, source code, Make, or an `.env` file. Do not reuse `DAWAH_WORKER_SECRET` or a Facebook token.

Then open GitHub → Actions → Auto photo cards → Run workflow. The workflow checks that the secret exists and is long enough before downloading Chromium; the Edge Function then confirms that both values match. A successful run should progress past `pending`, generate cards for approved queue items, and commit the card records. With no human-approved Quran queue items, it will report that there is nothing ready rather than publishing anything.

## Remaining launch blockers

1. Reconcile the failed Quran sequence 3 against the actual Facebook Page post before retrying or advancing.
2. Finish human review of the Bengali translation, footnotes and references for the next Quran items. Staging is delivered in batches of 100; the admin API now selects only pending-review rows so the next batch appears after staging.
3. Resolve Hadith dataset rights, translator attribution and exact numbering alignment; otherwise keep all Hadith slots blocked.
4. Set the same fresh, high-entropy `DAWAH_CARD_AUTO_SECRET` in GitHub Actions and Supabase Edge Function secrets; rerun the scheduled card workflow and verify the `pending` action succeeds.
5. Merge and deploy the current source-preserving admin, card-renderer, publisher-caption and public source-disclosure updates; verify deployed Edge Function versions match GitHub.
6. Run a no-publish end-to-end test of card generation, signed URL lookup, publisher claim/release, comment dispatch and retry recovery.
7. Obtain explicit owner authorization for one controlled Facebook test post before enabling live automation.
8. Only after the controlled test is reconciled, enable the global automation switch and monitor the six daily slots.

## Database migration ledger note

The connected production database changes were applied directly through SQL and then captured as migration files in this branch. The Supabase remote migration ledger has not yet been reconciled with the new 20261203... files. Before running `supabase db push` from a local checkout, reconcile the migration history with the actual production schema; do not reset or blindly repair the production database. The new indexes, grants and function definitions are idempotent, and the legacy-content reconciliation migration becomes a no-op once its rows are verified.

## Domain note

The Git-connected `dawah-com-source` Vercel project has `dawah-com-source.vercel.app` attached, but as of 2026-12-03 it has no production deployment alias; its deployments are previews. The separate legacy Vercel project `dawah-com` owns the current production alias `dawah-com.vercel.app`. After PR merge, verify that `dawah-com-source` receives a production deployment and that its domain aliases to it before switching the public link. `dawah.com` is not attached to either project and currently leads to a domain-parking page. Do not direct users to `dawah.com` as the live website until ownership and DNS are verified.

## Bengali-only cards — owner decision 2026-12-03
This supersedes the earlier "Arabic + Bengali on the card" layout and the "footnote markers preserved" rule.
- **Card:** Bengali translation only (no Arabic, no Bismillah), followed by an ornamental rule and the reference, e.g. `সূরা আল-ফাতেহা · আয়াত ৩`. Footnote markers such as `[১]` and a leading verse number are removed for display; every word is kept (the database is never changed; the gate checks the word sequence is unchanged).
- **Caption:** the same cleaned Bengali ayah, the formatted reference and the translation credit. No Arabic in the caption.
- **Comments:** the Arabic original, source links, tafsir and the Tanzil copyright/licence notice stay in the comment jobs (Arabic is not on the card or in the caption).
- **Code:** `tools/card-text.mjs` (clean/format helpers + tests), `tools/render-cards.mjs`, `dawah-card-for-post` (v5), migration `202612040001_auto_card_bengali_only_gate.sql` (commit gate now requires Bengali rendering evidence; human-review and Tanzil source checks are unchanged).
- **Not verified visually:** the build sandbox has no Bengali font, so the layout has not been seen rendered. Run the `Auto photo cards` workflow once and inspect the first card before enabling anything.
- **Blocker:** 6,233 Quran items are `pending_approval` and none has `reviewed_by` set, so `dawah_auto_card_pending` returns nothing. Human editorial review/approval of the Bengali text is still required before any card can be generated.

## Fully automatic approval — owner decision 2026-12-04
The owner chose fully automatic card creation and approval for Quran items (single pinned source: Tanzil Uthmani 1.1 SHA-verified for Arabic, QuranEnc for Bengali). Wrong posts are corrected by deleting them on Facebook.
- Migration `202612040002_automated_source_verified_review.sql` (applied to production): `private.dawah_content_queue.review_method` (`human` | `automated_source_verified`).
- `dawah_auto_card_pending` now also returns `pending_approval` Quran items, starting at the Quran slot's `next_sequence`, 3 per run.
- `dawah_auto_card_commit` no longer needs `reviewed_by`. After a card passes the Bengali-only rendering gate, the source/hash checks and the storage checks, the **same transaction** flips the queue row to `approved` with `review_method='automated_source_verified'` (reviewed_by stays NULL; it is never attributed to a person). An item without a valid card therefore never becomes publishable.
- `dawah_claim_next_content` accepts `reviewed_by IS NOT NULL OR review_method='automated_source_verified'`; every other claim check (card validation, source verification, hadith rights block, pause switch) is unchanged. Hadith remain blocked.
- Rollback test (production DB, rolled back): patch applies; pending returns sequences 4, 5, 6; commit passes the review/source/hash/gate checks and is stopped only by the intentionally missing storage object.
- **Not yet done:** `automation_enabled` is still `false`. The Quran slot `quran_stream` has `next_sequence=3`, but sequence 3 is `failed` (it was already posted by the old text-only fallback and must not be reposted); set `next_sequence=4` when enabling. First an owner-approved controlled test post, then enable.


## Caption and photo-card format update (2026-12-04)

- Quran and Hadith captions now share one layout: complete Arabic source text, one blank line, complete Bengali source translation, one blank line, and the reference only.
- The photo-card renderer now draws Bengali text only. It does not draw Arabic, reference, source credit, brand mark, or website footer. It refuses to truncate Bengali text.
- Comment publishing is out of scope for this format update and remains unchanged/paused by operator instruction.
- Source text is kept verbatim. Footnote markers embedded in a licensed translation are not silently removed; use a separately cleared marker-free translation/source before removing them.
- These changes are on the existing draft PR branch and are not merged or deployed to production yet.
