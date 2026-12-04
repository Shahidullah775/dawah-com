# Dawah.com — Technical Handover Notes

**Audit date:** 2026-12-04 (Asia/Dhaka)  
**Handover status:** NOT READY — active blockers remain.  
**Production site:** https://dawah-com-source.vercel.app/  
**Repository:** https://github.com/Shahidullah775/dawah-com  
**Supabase project ref:** hcanzohgtnzhchjnwfdw

## 1. System overview

- Static website hosted on Vercel. Production routes checked on 2026-12-04 and returned their expected HTML: `/`, `/quran.html`, `/hadith.html`, `/archive.html`, `/cards.html`, `/sources.html`, `/admin.html`. The extensionless paths `/quran`, `/hadith`, `/archive`, `/photo-cards`, `/sources`, `/admin` are not configured and return 404; use the exact `.html` paths shown here.
- Only `dawah-com-source.vercel.app` is attached to the Vercel project. No custom apex domain (such as `dawah.com`) is attached; confirm domain ownership and connect it only after the receiving owner approves DNS changes.
- Supabase project stores content, settings, story library, private queues, storage and scheduled jobs.
- Make Scheduled Publisher scenario: `8765714` (active; Facebook connection health was `ok` during audit).
- Make Comment Queue Dispatcher scenario: `8766765` (active; Facebook connection health was `ok` during audit).
- Story image collector Edge Function: `dawah-story-image-collector` v13 (bounded retry batch increased from 4 to 8 stories per run).
- Story card renderer Edge Function: `dawah-card-auto` v6.
- Story publisher worker: `dawah-autopost-worker` v14.
- Story publishing path currently uses Make Scheduled Publisher -> Supabase worker/card lookup -> Facebook -> save publication result.
- The duplicate `dawah-story-publish-worker` function exists but is not the active scheduled publishing path.

## 2. Publishing schedule (Asia/Dhaka)

### Quran and Hadith
- Quran: 05:45, 16:45, 20:45
- Sahih al-Bukhari: 09:00
- Sahih Muslim: 13:45
- Jami at-Tirmidhi: 18:15

### Stories
- 00:00, 07:00, 11:00, 15:15, 17:30, 19:30, 22:30

Seven recurring story cron jobs are active. The image collector cron runs every 10 minutes, with an 8-story retry batch. The one-off story post for 2026-12-04 at 22:00 Asia/Dhaka is a separate Cron job (job id 18); it must be verified after its scheduled time and must not be reported as published before the Facebook post ID is recorded.

## 3. Safety and publishing controls

- `private.dawah_settings.automation_enabled = true`
- `publishing_mode = approval`
- Timezone: `Asia/Dhaka`
- Keep Quran/Hadith publishing in approval mode. Do not switch to unrestricted automatic publishing.
- Story cards may be scheduled only after both source verification and visual review approval.
- Do not bypass translation/source rights checks.
- Never publish a story card with a rejected or pending visual review.
- Never retry an ambiguous Facebook post or comment until the external post state is reconciled.
- No secrets or tokens belong in this document. Credentials are stored in Supabase Vault, GitHub Actions Secrets and connected app accounts; rotate/re-authorize during ownership transfer.

## 4. Current verified state

- Story library contains 30 entries.
- One story was confirmed published (story 3); five others were approved and scheduled at the last database check.
- A 30-card renderer batch was run through GitHub Actions. Syntax, secret preflight and Bengali rendering smoke test passed; the batch job completed successfully.
- Visual review found 24 mismatched cards. They were rejected and detached from story rows; storage objects were not deleted.
- Search queries and exclusion terms for the 24 rejected stories were refined. The collector subsequently recovered images for four stories; those images still require card rendering and visual review.
- Nine story cards are currently approved and scheduled; one story has been published. Twenty rejected stories are not scheduled. No pending or rejected card is scheduled.
- Website production deployment is READY; production site returned HTTP 200. Main page, six exact `.html` routes and CSS/JS assets were fetched successfully. Do not use extensionless route aliases unless rewrites are added and tested. The served client JS contained no `service_role` or JWT-secret pattern in the read-only scan.
- Vercel has only the `dawah-com-source.vercel.app` project domain attached; custom domain setup remains unverified.
- The handover notes are committed in this repository at `docs/HANDOVER.md`.
- Make publisher and comment dispatcher are active; no incomplete execution was reported at the last check.

## 5. Outstanding blockers — do not mark handover complete

### A. Story image quality and supply
1. 22 of 30 story cards have been rejected during visual review because the image did not match the story/brief/mood. Two of those stories now have replacement cards visually approved and scheduled; 14 still lack acceptable images.
2. Eight replacement images have been collected and are queued for rendering/visual review. The collector is configured to retry up to eight stories per 10-minute cycle; each new card still requires manual visual review.
3. The library has only 30 stories and no verified automatic refill/rotation process after the library is exhausted.
4. Complete replacement collection, render, human visual review and scheduling. Never auto-approve the whole batch.

### B. Quran/Hadith content and rights
1. At the last audit, 6,231 Quran queue items were pending approval with rights flags set true; one pending item (sequence 5, Al-Kahf 18:10) used Tafhimul Quran and had rights unverified. A positive rights flag is not a substitute for content-by-content approval.
2. Two Quran items were in `needs_reconciliation`.
3. One already-published Quran item is Al-Fatiha sequence 4, marked `source_rights_verified = false`, with translation source recorded as Tafhimul Quran and no rights evidence URL. Its Facebook post ID is `1474802262379886_122104303767564645`. Do not silently delete/edit it; obtain rights-holder clarification and decide on a documented correction or takedown.
4. The Tafheemul Quran Bangla website's published terms say its text and other site content are protected and may not be reproduced, distributed or adapted without explicit permission: https://tafheemulquranbangla.com/tos/ . This is a rights warning, not proof that the website owns every edition of Tafhimul Quran; secure permission from the actual rights holder for the exact translation/edition before further reuse.
5. One Quran reconciliation item (sequence 6237 / Surah Al-Kahf 18:46) has inconsistent source links/translation provenance despite a positive rights flag. Its Facebook post exists, but its publication timestamp is not recorded; do not retry its comments until the content and post record are reconciled.
6. A second Quran reconciliation item (sequence 3, Al-Fatiha 1:3) identifies QuranEnc Bengali Zakaria v1.1.1 but has no rights evidence URL; its source links also include unrelated Tafheem and other translation sources. Verify the exact API text, footnotes, attribution and source provenance before changing its status.
7. Keep Quran/Hadith collectors inactive until the source and rights review process is ready.

### C. Comment queue
- 16 comments were posted at the last check.
- Two comments remain failed/held because their parent Quran post needs source-rights reconciliation. Do not blind-retry.

### D. Security hardening
- The GitHub repository is public. Read-only code search found service-role key references only as environment-variable names and no obvious `sk-`, GitHub token, AWS key or JWT literal patterns; this is not a substitute for GitHub secret-scanning/alert review or a full historical-secret audit.
- Supabase security advisor reported leaked-password protection disabled.
- It also reported `pg_net` installed in the `public` schema.
- RLS-enabled/no-policy findings include private and backup tables. These may be intentionally service-role-only; review exposure and access paths before adding policies.
- Review the advisor findings with the receiving administrator before changing production security settings.

### E. Handover ownership and credentials
- Confirm the receiving owner's GitHub, Vercel, Supabase, Make and Facebook access.
- Transfer/re-authorize integrations under the receiving owner's accounts.
- Rotate credentials after access is confirmed; do not send secrets in chat or commit them to Git.
- Verify billing, quotas, domains, recovery email/2FA, backup/restore ownership and monitoring with the receiving owner.

## 6. Final handover acceptance checklist

- [ ] 30 story entries have a suitable licensed image, rendered card and documented attribution.
- [ ] Every story card has passed visual review; no pending/rejected card is scheduled.
- [ ] Story replenishment/rotation is implemented and tested beyond the initial 30 entries.
- [ ] Quran/Hadith source, translation provenance, licensing and Arabic text are reviewed; unresolved items are quarantined.
- [ ] The published Quran item with unverified rights is reconciled and a documented decision is made.
- [ ] Failed comments and ambiguous post records are reconciled without duplicate publication.
- [ ] 22:00 one-off story and recurring story schedule are verified against actual Facebook post IDs.
- [ ] Supabase security findings are reviewed and accepted/remediated.
- [ ] Receiving owner has verified access, backups, billing and rotated credentials.
- [ ] Production smoke tests and a full scheduled cycle pass under the receiving owner's accounts.

**Until all applicable boxes above are verified, the project is operational but not handover-ready.**
