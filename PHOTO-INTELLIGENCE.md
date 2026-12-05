# Photo content intelligence

Single shared module: `supabase/functions/_shared/image-intel.mjs` (pure ESM, used by the Edge Function and by Node tests/CI).

**Baseline defects fixed**
- Collector regexes were double-escaped (`\\b`, `\\s`), so query cleaning/word splitting never worked and all "variants" were the same string; the video/PDF filter never matched.
- First licence-valid candidate won; no relevance scoring (a laptop photo could be stored).
- Mood only changed a dark overlay; no mood-aware photo choice. No duplicate detection; no image history use; one fixed template.

**Pipeline** (inside the existing `dawah-story-image-collector` → `render-story-cards` → publisher path; no second workflow)
classify → extract concepts (subject/place/objects/era/mood) → several distinct queries → candidates from Wikimedia Commons and Openverse (free) → score (relevance, licence evidence, quality, composition, mood) with hard rejects (technology, people, sacred-depiction risk, AI-generated, non-photo, curator exclude terms, incomplete licence, low resolution, mood mismatch) → history check (canonical URL incl. thumb/original, SHA-256, 64-bit dHash) → best-first download → store. If nothing passes: the story keeps its existing retry/backoff and no card is made (controlled skip). Diagnostics go to `image_selection_log` when the optional migration exists.

**Licence integrity**: a candidate needs an allowed licence name, an https licence URL, an https source URL and (for CC BY/BY-SA) creator/attribution. Nothing is inferred or invented.

**Visual**: `tools/story-card-core.mjs` keeps the legacy layout as `editorial_bottom` and adds `editorial_top`, `centered_veil`, `left_rail`, chosen by category/story number; night/dusk/day treatment from one table; geometry gate rejects clipped/overlapping text; hook is drawn verbatim or refused.

**Migration** `20261205090000_photo_intelligence_image_history.sql` is additive and NOT applied. The collector detects missing columns and falls back to the original columns.

**Limitations**: perceptual hash needs JPEG/PNG decoding (WebP → URL + SHA only); relevance uses metadata text, not pixels; CI previews use synthetic backgrounds (no licensed photos in CI); live Commons/Openverse selection and the Deno runtime path are production-only checks (pending).
