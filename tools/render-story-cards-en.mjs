// Render ENGLISH story photo cards from the already-vetted licensed photo of each story.
// Text is never altered or truncated: the English hook/title are drawn verbatim or the render fails.
import { chromium } from "playwright";
import { createHash } from "node:crypto";
import { HTML, SIZE, renderStoryCard } from "./story-card-core.mjs";
import { classifyContent, chooseTemplate, decideMood } from "../supabase/functions/_shared/image-intel.mjs";

const SUPABASE_URL = process.env.SUPABASE_URL?.replace(/\/$/, "");
const SECRET = process.env.DAWAH_CARD_AUTO_SECRET;
const API = SUPABASE_URL ? SUPABASE_URL + "/functions/v1/dawah-card-auto" : "";
if (!SUPABASE_URL || !SECRET || SECRET.length < 24) throw new Error("SUPABASE_URL and DAWAH_CARD_AUTO_SECRET are required.");

async function call(body) {
  const response = await fetch(API, { method: "POST", headers: { "content-type": "application/json", "x-dawah-auto-secret": SECRET },
    body: JSON.stringify(body), signal: AbortSignal.timeout(30000) });
  const raw = await response.text();
  let result; try { result = JSON.parse(raw); } catch { result = { raw }; }
  if (!response.ok) throw new Error(body.action + " HTTP " + response.status + ": " + JSON.stringify(result).slice(0, 240));
  return result;
}

const { items = [] } = await call({ action: "story_en_pending", limit: Number(process.env.LIMIT || 3) });
console.log("English stories waiting for photo cards: " + items.length);
if (!items.length) process.exit(0);

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: SIZE });
await page.setContent(HTML, { waitUntil: "networkidle" });
let failures = 0;
for (const item of items) {
  try {
    const photoResponse = await fetch(item.background_url, { signal: AbortSignal.timeout(25000) });
    if (!photoResponse.ok) throw new Error("background download HTTP " + photoResponse.status);
    const contentType = (photoResponse.headers.get("content-type") || "").split(";")[0].toLowerCase();
    if (!["image/jpeg", "image/png", "image/webp"].includes(contentType)) throw new Error("unsupported background content type");
    const photoBytes = Buffer.from(await photoResponse.arrayBuffer());
    if (photoBytes.length < 12000 || photoBytes.length > 12 * 1024 * 1024) throw new Error("background image size outside safe bounds");
    const backgroundHash = createHash("sha256").update(photoBytes).digest("hex");
    if (item.card_image_sha256 && backgroundHash !== item.card_image_sha256) throw new Error("background image SHA-256 mismatch");
    const photoDataUrl = "data:" + contentType + ";base64," + photoBytes.toString("base64");
    const category = classifyContent({ type: "story", title: item.title_bn || item.title_en, hook: item.card_hook_bn || item.card_hook_en, brief: item.card_visual_brief || "", query: item.image_search_query || "" }).category;
    const template = chooseTemplate({ category, mood: item.image_mood, storyNo: item.story_no });
    const rendered = await renderStoryCard(page, item, photoDataUrl, { template, mood: decideMood({ mood: item.image_mood }), lang: "en" });
    if (!rendered.ok || !rendered.fontOk || !rendered.noTruncation) throw new Error("render gate: " + (rendered.reason || "unknown"));
    const jpg = Buffer.from(await page.locator("#card").screenshot({ type: "jpeg", quality: 93 }));
    const cardHash = createHash("sha256").update(jpg).digest("hex");
    const signed = await call({ action: "story_en_upload_url", story_id: item.id, ext: "jpg" });
    const uploadUrl = SUPABASE_URL + "/storage/v1/object/upload/sign/" + signed.bucket + "/" + signed.path + "?token=" + encodeURIComponent(signed.token);
    const upload = await fetch(uploadUrl, { method: "PUT", headers: { "content-type": "image/jpeg" }, body: jpg, signal: AbortSignal.timeout(25000) });
    if (!upload.ok) throw new Error("story card upload HTTP " + upload.status);
    const gate = { ok: true, language: "en", no_truncation: true, font_loaded: true, background_hash_verified: true,
      hook_font_px: rendered.hookFontPx, hook_lines: rendered.hookLines, card_template: rendered.template, content_category: category };
    const committed = await call({ action: "story_en_commit", story_id: item.id, card_path: signed.path, sha256: cardHash, gate, title: item.title_en, hook: item.card_hook_en });
    if (committed.success !== true) throw new Error("english card commit refused: " + JSON.stringify(committed).slice(0, 300));
    console.log("story #" + item.story_no + " English card persisted (en_status=ready)");
  } catch (error) {
    failures++;
    console.error("story #" + item.story_no + " English card not committed: " + String(error).slice(0, 400));
  }
}
await browser.close();
if (failures) process.exit(1);
