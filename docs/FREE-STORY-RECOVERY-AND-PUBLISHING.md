# Free-source story recovery and publication plan

## Objective
Build a no-TinyFish, free-first pipeline that discovers Islamic and ethical narrative texts, preserves provenance, and publishes only items that pass machine-verifiable rights, source, content, and card gates. No per-story approval queue is required: candidates either pass every gate automatically or are excluded/held automatically. A held item is not published.

## Non-negotiable operating rules
- Do not call TinyFish, paid research services, paid APIs, or paid feeds.
- Never copy a modern copyrighted book or translation merely because it is online, attributed, or free to read.
- Treat the original work, translation, edition, introduction, annotations, and images as separate rights objects.
- Store metadata and a link only when rights are unknown or the source is merely a free-to-read copy.
- Publish only when the exact text/translation has a recorded reuse basis and evidence URL that permits the intended online publication and adaptation/translation.
- Do not invent author, book, translator, source, Quran, or Hadith references. Do not label general Urdu/Persian/Arabic fiction as Islamic without evidence in the text/source.
- The Facebook first comment must contain only the author and book:
  📚 লেখক: [লেখকের নাম]
  📖 বই: [বইয়ের নাম]

## Free discovery sources
1. Islamic Internet Archives — use its feed for metadata discovery only unless an individual work is explicitly marked public domain or permission-granted and the item page supplies the relevant evidence. Its permissions policy distinguishes public-domain texts, permission-hosted texts, and links to free copies.
2. Wikisource / Wikimedia projects — discover historical source texts and use the page-level licence/attribution metadata. Check the exact work and any translator/edition separately. If using CC BY-SA material, preserve attribution and share-alike obligations for derivatives.
3. Library of Congress / university digital collections — use item-level rights statements as evidence leads. A manuscript image or catalogue record is not permission for a modern translation.
4. Project Gutenberg / Standard Ebooks — use only exact editions whose rights statements permit the intended use; do not assume every translation or regional edition is public domain.
5. Internet Archive / HathiTrust — discovery and reading only unless the exact item has a reliable rights statement permitting reuse. A downloadable scan is not itself a reuse licence.

## Author and language policy
- Bengali contemporary authors (including Arif Azad): metadata and official publisher/author links only unless written permission or an explicit reuse licence is recorded.
- Arabic and Persian classics (e.g. Saadi, Rumi, Ibn al-Muqaffa): the underlying work may be old, but every translation and edition is checked independently.
- Urdu/Pakistani writers: collect only specifically identified works; do not classify all Urdu fiction as Islamic. Modern anthologies and translations remain metadata-only without permission.
- For each source item, store original language, author, exact book/collection, translator/editor, edition/publication year, item URL, rights evidence URL, licence/basis, and attribution requirements.

## Automated pipeline stages
1. Discover: read allowlisted RSS/Atom feeds or public catalogue/API endpoints using HTTPS, strict host allowlisting, request size/time limits, and safe redirect/DNS controls.
2. Normalize: extract title, author, book, language, translator, edition, canonical item URL, source publication date, and full text only where the source permits it.
3. Deduplicate: normalize text and compare SHA-256 hashes; keep a canonical source record.
4. Rights gate: require item-level evidence and an allowlisted basis (public_domain, cc_by, cc_by_sa, or permission_granted). Unknown/ambiguous rights become metadata-only and never enter the publication queue.
5. Content gate: verify that the work is actually a story/narrative suitable for Dawah.com; reject unrelated material, satire or fiction presented as religious fact, weakly sourced anecdotes, and unsupported Quran/Hadith attributions. No generative invention of sacred quotations.
6. Bengali preparation: use a source-grounded translation/adaptation workflow. Preserve source meaning, mark it as a translation/adaptation where applicable, and retain original title and bibliographic data. If the model cannot preserve meaning or the source is ambiguous, hold rather than publish.
7. Image/card gate: use only original generated artwork or images with verified reuse rights and required attribution. Confirm card render, image URL, licence, attribution, and visual integrity before publishing.
8. Automatic publish eligibility: insert into the existing story library only after all gates pass. Set the existing required publication fields and retain a complete audit trail. Existing publisher schedules remain the only publishing mechanism until end-to-end tests pass.
9. Post-publish verification: record the Facebook post ID, verify the post exists, and enqueue the author/book-only first comment. Idempotency keys prevent duplicate posts/comments.

## Existing implementation findings (6 December 2026)
- The current branch feat/islamic-story-auto-collector has successful GitHub Actions runs for the collector/function CI, site JavaScript validation, and auto story photo cards.
- The collector currently stages feed candidates and explicitly returns publication_performed=false; it does not create card-ready dawah_story_library rows or publish.
- The current URL checks reject several unsafe host forms but do not pin DNS resolution or prevent DNS rebinding. Do not deploy until SSRF protections are completed.
- The registered Islamic Internet Archives feed is enabled for metadata discovery, with rights_basis=unknown and rights_verified=false. It must not store full text or auto-publish.
- The existing production story library currently has 30 rows: 14 published and 16 scheduled. Preserve these records and the active publisher schedules.
- The previous TinyFish dataset contains 250 candidate records, not 250 complete Bengali stories. It is not part of this free-source pipeline and must not be accessed through TinyFish.

## Activation checklist
- [ ] Add a free-source adapter with robust DNS/IP/redirect protections and domain allowlisting.
- [ ] Add a source/edition rights evidence model and fail-closed rights gate.
- [ ] Add automated content suitability and provenance checks with a deterministic hold/reject outcome (no approval queue).
- [ ] Add Bengali translation/adaptation checks and source traceability.
- [ ] Integrate only with the existing story-card generator after asset rights checks.
- [ ] Map complete records into dawah_story_library without changing existing stories.
- [ ] Run unit, integration, duplicate-post, retry, and rollback tests.
- [ ] Deploy only after checks pass; first run in dry-run mode and verify candidate counts.
- [ ] Enable gradual automatic publishing only for fully eligible records; all others remain metadata-only or rejected.

## Current status
This document is a build specification, not a deployment. No production schema, Edge Function, Make scenario, Facebook page, or live story was changed by adding this document.
