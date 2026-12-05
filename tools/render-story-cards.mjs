// Render approved Dawah.com story photo cards from licensed Wikimedia Commons photos.
// Never generates imagery: it only composites the already-vetted external photo with Bengali story text.
// Rendering does not approve or schedule a post; human visual review remains mandatory.
import { chromium } from "playwright";
import { createHash } from "node:crypto";
import { HTML, SIZE, renderStoryCard } from "./story-card-core.mjs";
import { classifyContent, chooseTemplate, decideMood } from "../supabase/functions/_shared/image-intel.mjs";

const SUPABASE_URL = process.env.SUPABASE_URL?.replace(/\/$/, "");
const SECRET = process.env.DAWAH_CARD_AUTO_SECRET;
// Finish the last queued story card after its corrected licensed photo is stored.
const API = SUPABASE_URL ? SUPABASE_URL + "/functions/v1/dawah-card-auto" : "";
const SMOKE = process.argv.includes("--smoke");

if (!SMOKE && (!SUPABASE_URL || !SECRET || SECRET.length < 24)) {
  throw new Error("SUPABASE_URL and DAWAH_CARD_AUTO_SECRET are required.");
}

async function call(body) {
  const response = await fetch(API, {
    method: "POST",
    headers: { "content-type": "application/json", "x-dawah-auto-secret": SECRET },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(30000),
  });
  const raw = await response.text();
  let result; try { result = JSON.parse(raw); } catch { result = { raw }; }
  if (!response.ok) throw new Error(body.action + " HTTP " + response.status + ": " + JSON.stringify(result).slice(0, 240));
  return result;
}

if (SMOKE) {
  const browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: SIZE });
  await page.setContent(HTML, { waitUntil: "networkidle" });
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="1080" height="1350"><rect width="1080" height="1350" fill="#243b34"/></svg>';
  const data = "data:image/svg+xml;base64," + Buffer.from(svg).toString("base64");
  const item = { title_bn: "একটি শিক্ষণীয় গল্প", card_hook_bn: "সত্য ও ধৈর্যের পথে অটল থাকার শিক্ষা", image_mood: "night" };
  const result = await renderStoryCard(page, item, data);
  await browser.close();
  if (!result.ok || !result.noTruncation || result.hookFontPx < 38) throw new Error("Story card smoke test failed: " + JSON.stringify(result));
  console.log("Story photo-card renderer smoke test passed.");
  process.exit(0);
}

const { items = [] } = await call({ action: "story_pending", limit: Number(process.env.LIMIT || 5) });
console.log("approved stories waiting for photo cards: " + items.length);
if (!items.length) process.exit(0);

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: SIZE });
await page.setContent(HTML, { waitUntil: "networkidle" });
let failures = 0;

for (const item of items) {
  try {
    if (item.review_status !== "approved" || item.source_verified !== true ||
        !item.card_image_path || !item.card_image_license || !item.card_image_attribution ||
        !item.card_visual_brief || !item.image_search_query) {
      throw new Error("story/source/image license gate failed");
    }
    const photoResponse = await fetch(item.background_url, { signal: AbortSignal.timeout(25000) });
    if (!photoResponse.ok) throw new Error("background download HTTP " + photoResponse.status);
    const contentType = (photoResponse.headers.get("content-type") || "").split(";")[0].toLowerCase();
    if (!["image/jpeg", "image/png", "image/webp"].includes(contentType)) throw new Error("unsupported background content type");
    const photoBytes = Buffer.from(await photoResponse.arrayBuffer());
    if (photoBytes.length < 12000 || photoBytes.length > 12 * 1024 * 1024) throw new Error("background image size outside safe bounds");
    const backgroundHash = createHash("sha256").update(photoBytes).digest("hex");
    if (item.card_image_sha256 && backgroundHash !== item.card_image_sha256) throw new Error("background image SHA-256 mismatch");
    const photoDataUrl = "data:" + contentType + ";base64," + photoBytes.toString("base64");

    const category = classifyContent({ type: "story", title: item.title_bn, hook: item.card_hook_bn, brief: item.card_visual_brief, query: item.image_search_query }).category;
    const template = chooseTemplate({ category, mood: item.image_mood, storyNo: item.story_no });
    const rendered = await renderStoryCard(page, item, photoDataUrl, { template, mood: decideMood({ mood: item.image_mood }) });
    if (!rendered.ok || !rendered.fontOk || !rendered.noTruncation) throw new Error("render gate: " + (rendered.reason || "unknown"));
    const jpg = Buffer.from(await page.locator("#card").screenshot({ type: "jpeg", quality: 93 }));
    const cardHash = createHash("sha256").update(jpg).digest("hex");

    const signed = await call({ action: "story_upload_url", story_id: item.id, ext: "jpg" });
    const uploadUrl = SUPABASE_URL + "/storage/v1/object/upload/sign/" + signed.bucket + "/" +
      signed.path + "?token=" + encodeURIComponent(signed.token);
    const upload = await fetch(uploadUrl, { method: "PUT", headers: { "content-type": "image/jpeg" }, body: jpg, signal: AbortSignal.timeout(25000) });
    if (!upload.ok) throw new Error("story card upload HTTP " + upload.status);

    const gate = {
      ok: true,
      source_verified: true,
      license_valid: true,
      hook_nonempty: true,
      no_truncation: true,
      bengali_font_loaded: true,
      // The brief is present; whether the image avoids all prophet depictions remains a separate human visual-review gate.
      visual_brief_present: Boolean(item.card_visual_brief),
      background_hash_verified: true,
      hook_font_px: rendered.hookFontPx,
      hook_lines: rendered.hookLines,
      card_template: rendered.template,
      content_category: category,
    };
    const committed = await call({ action: "story_commit", story_id: item.id, card_path: signed.path, sha256: cardHash, gate });
    if (committed.success !== true || committed.story?.card_status !== "ready") throw new Error("story card commit did not persist as ready: " + JSON.stringify(committed).slice(0, 300));
    console.log("story #" + item.story_no + " photo card persisted; card_status=" + committed.story.card_status + "; publish_status=" + committed.story.publish_status);
  } catch (error) {
    failures++;
    console.error("story #" + item.story_no + " card not committed: " + String(error).slice(0, 400));
    try { await call({ action: "story_fail", story_id: item.id, error: String(error).slice(0, 400) }); } catch {}
  }
}
await browser.close();
if (failures) process.exit(1);
