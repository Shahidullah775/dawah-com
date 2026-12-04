# Dawah.com deployment status

## Live audit — 2026-12-03

### Verified production state
- Git-connected production project: `dawah-com-source`.
- Latest production deployment: READY on `main`, commit `968777c993b73283fa897e5d98228ad6fadffce4` (verified 2026-12-03).
- Stable production alias: https://dawah-com-source.vercel.app/
- The separate legacy project/domain `https://dawah-com.vercel.app/` is still attached to the older Vercel project. Do not transfer the domain or assume it receives updates until the owner approves a cutover.
- The admin route is `/admin.html`. One Auth user with the admin role already exists; first-admin bootstrap is not required. Authenticated login and form submission still need owner verification.

### Current content and publishing state
- Public website currently contains 2 published Quran records. Their Arabic text is reconciled to the pinned Tanzil Uthmani 1.1 reference; Bengali translation and footnotes were left unchanged.
- Quran queue: 6,233 items pending human approval, 2 published, 1 failed/ambiguous. Quran next sequence is 3.
- Hadith staging: all records remain pending review; none are approved or published. The staging importer now separates upstream source-file numbers from the contiguous publication sequence and accepts multiple edition variants in one source file.
- Hadith source review still requires translator attribution, source redistribution-rights evidence, and scholarly review. Do not bulk-approve staging records.
- The publisher and comment dispatcher remain intentionally gated because `private.dawah_settings.automation_enabled = false` and `publishing_mode = approval`. Six publisher cron entries are active, but the worker returns `paused` while the global switch is false. No new live Facebook publishing was enabled during this audit.
- Existing Facebook sequences 1 and 2 must not be reposted. Sequence 3 has an ambiguous historical external post reference and must be checked in the Page before retrying.

### Security and storage
- Public roles have SELECT-only access to `dawah_public_content`, restricted by RLS to published rows. Public roles have no table grants on staging, queue, slot, or log tables.
- Supabase Auth leaked-password protection is currently disabled; enable it in the Auth security settings before inviting more users.
- The deterministic Auto Cards workflow writes generated card files to the private Supabase Storage bucket. No card was generated in this audit because there are no eligible human-approved queue items. The separate AI Photo Card Studio uses AI Gateway and must not be used without an explicit spend budget.
- The latest scheduled Auto Cards workflow failed at its read-only `pending` request with HTTP 401 `unauthorized`. GitHub's secret-presence preflight passed, so the dedicated `DAWAH_CARD_AUTO_SECRET` is either missing on the Supabase Edge Function or does not match the GitHub Actions secret. The owner must set the same fresh 32+ character value in both secret stores before card automation can work. Never reuse `DAWAH_WORKER_SECRET` or a Facebook token, and never paste the value into chat.
- The `pg_net` extension remains in the public schema; do not move it casually because scheduled HTTP jobs depend on it.

### Migration ledger warning
- The remote database currently reports 55 applied migrations. Several historical migration files in this repository do not have filenames matching the remote migration versions, and some applied historical migrations are absent from the repository.
- The nine migrations applied during the 2026-12-03 audit were recorded remotely as versions `20261203165135`, `20261203165137`, `20261203165139`, `20261203165141`, `20261203165142`, `20261203165145`, `20261203165147`, `20261203170412`, and `20261203171746`; repository filenames currently use different timestamps.
- Both Quran and hadith import finish functions now align `next_run_at` to the next quarter-hour boundary. Existing hadith cursors were aligned to `17:30:00 UTC` after detecting that `now() + 15 minutes` drifted a few seconds past the exact `*/15` cron tick.
- **Do not run `supabase db push` or bulk-apply the repository migration directory** until the migration ledger and archived source files are reconciled. Continue using reviewed, individually applied migrations and record their returned remote versions.


## Source repository
- GitHub: https://github.com/Shahidullah775/dawah-com
- Production branch: main
- Source of truth: repository files, not manual edits in Vercel.

## Git-connected Vercel project
- Project: dawah-com-source
- Project ID: prj_LgnP1sDakvU3GujQQK3dwpVPUdZG
- Repository: Shahidullah775/dawah-com
- Branch: main
- Verified production alias: https://dawah-com-source.vercel.app/
- Latest deployment: READY, target `production`, commit `968777c993b73283fa897e5d98228ad6fadffce4`
- Future pushes to main automatically trigger deployments for this linked project.

## Existing public project
- Project: dawah-com
- Project ID: prj_ZkZSV5n4ANIYs6oiWREdR9EHTg4n
- Public URL: https://dawah-com.vercel.app/
- This existing project is not Git-linked. Its current public domain remains attached here.
- Do not assume Git pushes update this existing project until the domain/project migration is deliberately completed and verified.

## Supabase
- Project ref: hcanzohgtnzhchjnwfdw
- Public content is served from public.dawah_public_content.
- The public read policy permits SELECT only for rows where is_published = true.
- Admin operations are performed by the authenticated Edge Function and service-role database routines. Never expose the service-role key in browser code or source control.

## Current publishing state
- Quran stream: 05:45, 16:45, 20:45 Asia/Dhaka
- Sahih al-Bukhari: 09:00
- Sahih Muslim: 13:45
- Jami at-Tirmidhi: 18:15
- The four slot records are enabled. `quran_stream` has `next_sequence = 3`; Bukhari, Muslim and Tirmidhi each have `next_sequence = 1`.
- Two Quran records are already published. One legacy sequence-3 Facebook post remains under reconciliation.
- Facebook publishing is not authorized for new posts. Keep automation disabled until owner reconciliation, editorial review, card generation and end-to-end no-publish tests are complete.

## Release checklist
1. Review source changes in GitHub.
2. Verify the Git-linked Vercel deployment.
3. Verify public content reads and admin authorization.
4. Apply and verify database migrations.
5. Configure Facebook Page credentials securely in server-side secrets only.
6. Test a single approved post end-to-end before enabling recurring publishing.
7. Transfer the public domain only after the Git-linked deployment has been fully verified.

## Secrets
Never commit Supabase service-role keys, Facebook access tokens, passwords, or other private credentials.

## Historical production deployment — 2026-11-24
- Latest Git-linked production deployment: READY.
- Commit: `db24db5fc6be5d6719f1e71e6d39a28ee78b119b` (Admin Panel content-editor source fields).
- Production alias: https://dawah-com-source.vercel.app/
- The admin HTML route returns HTTP 200 from the production deployment. Authenticated browser login and end-to-end form submission still require an administrator session to verify.

## Historical Photo Card Studio deployment notes
These steps predate the 2026-12-03 migration-ledger audit. Do not rerun the listed migration filenames until the ledger warning above is resolved.

1. Apply migrations `202611240006_dawah_photocards.sql`, `202611240007_dawah_photocards_website.sql`, `202611240008_dawah_worker_card_lookup.sql`, `20261124160204_revoke_public_staging_table_access.sql`, `20261124160743_index_foreign_keys_and_remove_duplicate.sql`, `20261124161108_recover_comment_jobs_with_recorded_external_id.sql`, `20261124161254_normalize_quran_surah_references.sql`.
2. Deploy Edge Functions: `dawah-card-api` (verify_jwt=true, staff only), `dawah-public-cards` (verify_jwt=false, read-only), `dawah-card-for-post` (verify_jwt=false, protected by `x-dawah-worker-secret`).
3. AI backgrounds need the Edge Function secret `AI_GATEWAY_API_KEY` (Vercel AI Gateway key with a spend budget and expiry). Enter it via the Supabase dashboard secrets prompt only; never in chat, Git or the browser. Optional: `DAWAH_IMAGE_MODEL` (default `bytedance/seedream-5.5`), `DAWAH_PLANNER_MODEL`, `DAWAH_AI_HOURLY_LIMIT` (default 20).
4. Storage buckets `dawah-card-images` and `dawah-cards` are private; the browser only receives short-lived signed URLs.
5. Merge the `feature/photocard-studio-rebased` PR to `main` to publish `admin.html`, `assets/photocard.js`, `cards.html` and nav links. Verify with a real admin login (create, save, approve, publish to website) before relying on it.
6. Do not add the card image to the Facebook scenario until the owner explicitly approves.
