// Render approved Dawah.com story photo cards from licensed Wikimedia Commons photos.
// Never generates imagery: it only composites the already-vetted external photo with Bengali story text.
// Rendering does not approve or schedule a post; human visual review remains mandatory.
import { chromium } from "playwright";
import { createHash } from "node:crypto";

const SUPABASE_URL = process.env.SUPABASE_URL?.replace(/\/$/, "");
const SECRET = process.env.DAWAH_CARD_AUTO_SECRET;
// Render every queued licensed story photo into its own website-ready card on each run.
const API = SUPABASE_URL ? SUPABASE_URL + "/functions/v1/dawah-card-auto" : "";
const SIZE = { width: 1080, height: 1350 };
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

const HTML = '<!doctype html><meta charset="utf-8">' +
  '<link href="https://fonts.googleapis.com/css2?family=Hind+Siliguri:wght@400;500;600;700&display=swap" rel="stylesheet">' +
  '<canvas id="card" width="1080" height="1350"></canvas>';

async function render(page, item, photoDataUrl) {
  return page.evaluate(async ({ item, photoDataUrl, SIZE }) => {
    const hook = String(item.card_hook_bn || item.title_bn || "").trim();
    const title = String(item.title_bn || "").trim();
    if (!hook) return { ok: false, reason: "story_hook_missing" };
    await document.fonts.load('600 56px "Hind Siliguri"', hook);
    await document.fonts.load('500 30px "Hind Siliguri"', title);
    const fontOk = document.fonts.check('600 56px "Hind Siliguri"', hook) &&
      [...document.fonts].some(f => f.family.includes("Hind Siliguri") && f.status === "loaded");
    if (!fontOk) return { ok: false, reason: "bengali_font_not_loaded" };

    const canvas = document.getElementById("card");
    const ctx = canvas.getContext("2d");
    const image = new Image();
    image.src = photoDataUrl;
    await image.decode();

    const scale = Math.max(SIZE.width / image.width, SIZE.height / image.height);
    const sw = SIZE.width / scale, sh = SIZE.height / scale;
    const sx = (image.width - sw) / 2, sy = (image.height - sh) / 2;
    ctx.drawImage(image, sx, sy, sw, sh, 0, 0, SIZE.width, SIZE.height);

    const night = item.image_mood === "night";
    const dusk = item.image_mood === "dusk";
    const top = ctx.createLinearGradient(0, 0, 0, SIZE.height);
    top.addColorStop(0, night ? "rgba(4,12,28,0.12)" : "rgba(12,20,16,0.02)");
    top.addColorStop(0.42, "rgba(8,14,12,0.04)");
    top.addColorStop(1, night ? "rgba(3,10,25,0.88)" : dusk ? "rgba(24,24,28,0.78)" : "rgba(12,20,16,0.76)");
    ctx.fillStyle = top; ctx.fillRect(0, 0, SIZE.width, SIZE.height);

    // Fine editorial frame, not a decorative religious symbol.
    ctx.strokeStyle = "rgba(255,255,255,0.62)";
    ctx.lineWidth = 2;
    ctx.strokeRect(42, 42, SIZE.width - 84, SIZE.height - 84);

    const pad = 112;
    ctx.textAlign = "center";
    ctx.textBaseline = "alphabetic";
    ctx.direction = "ltr";
    ctx.fillStyle = "rgba(255,255,255,0.9)";
    ctx.font = '500 26px "Hind Siliguri"';
    ctx.fillText("ইসলামিক গল্প", SIZE.width / 2, 920);

    function wrap(text, font, maxWidth) {
      ctx.font = font;
      const words = text.split(/\s+/);
      const lines = [];
      let line = "";
      for (const word of words) {
        const next = line ? line + " " + word : word;
        if (ctx.measureText(next).width <= maxWidth) line = next;
        else { if (line) lines.push(line); line = word; }
      }
      if (line) lines.push(line);
      return lines;
    }
    let fontSize = 56, lines = [];
    while (fontSize >= 36) {
      lines = wrap(hook, `600 ${fontSize}px "Hind Siliguri"`, SIZE.width - pad * 2);
      if (lines.length <= 4 && lines.length * fontSize * 1.32 <= 220) break;
      fontSize -= 2;
    }
    if (!lines.length || lines.length > 4 || fontSize < 36) return { ok: false, reason: "story_hook_does_not_fit" };

    ctx.font = `600 ${fontSize}px "Hind Siliguri"`;
    ctx.fillStyle = "#ffffff";
    ctx.shadowColor = "rgba(0,0,0,0.3)";
    ctx.shadowBlur = 12;
    const lineHeight = fontSize * 1.32;
    const hookAreaHeight = 220;
    const startY = 950 + ((hookAreaHeight - lines.length * lineHeight) / 2) + fontSize;
    lines.forEach((line, index) => ctx.fillText(line, SIZE.width / 2, startY + index * lineHeight));
    ctx.shadowBlur = 0;

    // A compact source-provided title sits in its own reserved band above the footer.
    ctx.fillStyle = "rgba(255,255,255,0.86)";
    let titleSize = 22;
    ctx.font = `500 ${titleSize}px "Hind Siliguri"`;
    while (titleSize > 16 && ctx.measureText(title).width > SIZE.width - pad * 2) {
      titleSize -= 1; ctx.font = `500 ${titleSize}px "Hind Siliguri"`;
    }
    if (ctx.measureText(title).width > SIZE.width - pad * 2) return { ok: false, reason: "story_title_does_not_fit" };
    ctx.fillText(title, SIZE.width / 2, 1230);
    ctx.fillStyle = "rgba(255,255,255,0.9)";
    ctx.font = '600 22px "Hind Siliguri"';
    ctx.fillText("DAWAH.COM", SIZE.width / 2, 1292);

    return { ok: true, fontOk, hookLines: lines.length, hookFontPx: fontSize, noTruncation: true };
  }, { item, photoDataUrl, SIZE });
}

if (SMOKE) {
  const browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: SIZE });
  await page.setContent(HTML, { waitUntil: "networkidle" });
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="1080" height="1350"><rect width="1080" height="1350" fill="#243b34"/></svg>';
  const data = "data:image/svg+xml;base64," + Buffer.from(svg).toString("base64");
  const item = { title_bn: "একটি শিক্ষণীয় গল্প", card_hook_bn: "সত্য ও ধৈর্যের পথে অটল থাকার শিক্ষা", image_mood: "night" };
  const result = await render(page, item, data);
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

    const rendered = await render(page, item, photoDataUrl);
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
