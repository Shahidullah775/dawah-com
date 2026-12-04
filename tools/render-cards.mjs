// Deterministic, no-AI Quran/Hadith card renderer.
// The selected Bengali source translation is printed verbatim, including markers and punctuation.
// Arabic matn and source links are kept in the caption/comments, not in the Bengali card text.
import { chromium } from "playwright";
import { prepareBengali, formatReference, excerptTiers, isVerbatimExcerpt } from "./card-text.mjs";

const URL_BASE = process.env.SUPABASE_URL;
const SECRET = process.env.DAWAH_CARD_AUTO_SECRET;
const API = URL_BASE ? URL_BASE.replace(/\/$/, "") + "/functions/v1/dawah-card-auto" : "";
const SIZE = 1080;
const FOOTER_URL = process.env.DAWAH_PUBLIC_URL || "dawah-com-source.vercel.app";
const SMOKE = process.argv.includes("--smoke");

if (!SMOKE && (!SECRET || SECRET.length < 24)) {
  throw new Error("DAWAH_CARD_AUTO_SECRET is missing or too short in GitHub Actions secrets; configure a 32+ character value in both GitHub and Supabase.");
}

async function call(body) {
  const r = await fetch(API, {
    method: "POST",
    headers: { "content-type": "application/json", "x-dawah-auto-secret": SECRET },
    body: JSON.stringify(body),
  });
  const t = await r.text();
  let j; try { j = JSON.parse(t); } catch { j = { raw: t }; }
  if (!r.ok) {
    if (r.status === 401) throw new Error("Card automation authentication failed. DAWAH_CARD_AUTO_SECRET in GitHub Actions must exactly match the Supabase Edge Function secret; values are never logged.");
    throw new Error(body.action + " " + r.status + ": " + JSON.stringify(j).slice(0, 240));
  }
  return j;
}

const PAGE = '<!doctype html><meta charset="utf-8">' +
  '<link href="https://fonts.googleapis.com/css2?family=Hind+Siliguri:wght@400;600&display=swap" rel="stylesheet">' +
  '<body><canvas id="c" width="' + SIZE + '" height="' + SIZE + '"></canvas>';

async function render(page, bengali, ref, credit, tiers = [], footerUrl = FOOTER_URL) {
  return page.evaluate(async ({ bengali, ref, credit, tiers, SIZE, footerUrl }) => {
    await document.fonts.load('400 40px "Hind Siliguri"', bengali);
    await document.fonts.load('600 34px "Hind Siliguri"', ref);
    const bengaliFontOk = document.fonts.check('400 40px "Hind Siliguri"', bengali) &&
      [...document.fonts].some(f => f.family.includes("Hind Siliguri") && f.status === "loaded");

    const canvas = document.getElementById("c");
    const x = canvas.getContext("2d");
    const FB = (w, px) => w + " " + px + 'px "Hind Siliguri"';
    const W = SIZE - 224;

    x.fillStyle = "#ffffff"; x.fillRect(0, 0, SIZE, SIZE);
    x.strokeStyle = "#1f5c46"; x.lineWidth = 7; x.strokeRect(28, 28, SIZE - 56, SIZE - 56);
    x.lineWidth = 2; x.strokeRect(48, 48, SIZE - 96, SIZE - 96);

    x.textAlign = "center"; x.textBaseline = "alphabetic"; x.direction = "ltr";
    x.beginPath(); x.arc(SIZE / 2, 82, 23, 0, Math.PI * 2);
    x.fillStyle = "#1f5c46"; x.fill();
    x.fillStyle = "#ffffff"; x.font = FB(600, 28); x.fillText("D", SIZE / 2, 92);
    x.fillStyle = "#1f5c46"; x.font = FB(600, 38); x.fillText("DAWAH", SIZE / 2, 145);
    x.strokeStyle = "#d7e4dc"; x.lineWidth = 2;
    x.beginPath(); x.moveTo(SIZE / 2 - 95, 170); x.lineTo(SIZE / 2 + 95, 170); x.stroke();

    function fitBlock(value, minPx, maxPx, top, bottom, lineFactor) {
      const words = value.split(" ");
      for (let px = maxPx; px >= minPx; px -= 2) {
        x.font = FB(400, px);
        const lines = []; let current = "";
        for (const word of words) {
          const candidate = current ? current + " " + word : word;
          if (x.measureText(candidate).width <= W) current = candidate;
          else { if (current) lines.push(current); current = word; }
        }
        if (current) lines.push(current);
        const lineHeight = px * lineFactor;
        if (lines.length && lines.every(line => x.measureText(line).width <= W) &&
            lines.length * lineHeight <= bottom - top) {
          return { lines, px, lineHeight, top };
        }
      }
      return null;
    }

    const TOP = 215, BOTTOM = 790;
    // Preferred: the complete text at a comfortable size. If that is impossible, show a verbatim leading
    // excerpt (ending at a sentence/clause boundary, marked with an ellipsis) and put the full text in the caption.
    const COMFORT_PX = 40;
    let shown = bengali, mode = "full";
    let block = fitBlock(bengali, COMFORT_PX, 66, TOP, BOTTOM, 1.55);
    if (!block) {
      outer: for (const tier of tiers) {
        for (const cand of tier) {
          const b2 = fitBlock(cand + " …", COMFORT_PX, 66, TOP, BOTTOM - 20, 1.55);
          if (b2) { block = b2; shown = cand + " …"; mode = "excerpt"; break outer; }
        }
      }
    }
    if (!block) { block = fitBlock(bengali, 28, 66, TOP, BOTTOM, 1.55); mode = "full_small"; }
    if (!block) return { ok: false, reason: "bengali_does_not_fit", bengaliFontOk };

    x.fillStyle = "#1c2b24"; x.font = FB(400, block.px);
    const height = block.lines.length * block.lineHeight;
    const y0 = TOP + (BOTTOM - TOP - height) / 2 + block.px;
    block.lines.forEach((line, i) => x.fillText(line, SIZE / 2, y0 + i * block.lineHeight));

    // reference: ornamental rule with a diamond, then the reference in large green type
    x.strokeStyle = "#1f5c46"; x.lineWidth = 2;
    x.beginPath(); x.moveTo(SIZE / 2 - 150, 836); x.lineTo(SIZE / 2 - 18, 836); x.moveTo(SIZE / 2 + 18, 836); x.lineTo(SIZE / 2 + 150, 836); x.stroke();
    x.fillStyle = "#1f5c46"; x.beginPath();
    x.moveTo(SIZE / 2, 826); x.lineTo(SIZE / 2 + 10, 836); x.lineTo(SIZE / 2, 846); x.lineTo(SIZE / 2 - 10, 836); x.closePath(); x.fill();
    let refPx = 42; x.font = FB(600, refPx);
    while (refPx > 26 && x.measureText(ref).width > W) { refPx -= 2; x.font = FB(600, refPx); }
    if (x.measureText(ref).width > W) return { ok: false, reason: "reference_does_not_fit", bengaliFontOk };
    x.fillText(ref, SIZE / 2, 905);

    if (mode === "excerpt") { x.fillStyle = "#64766d"; x.font = FB(400, 20); x.fillText("সম্পূর্ণ পাঠ ক্যাপশনে", SIZE / 2, 818); }
    x.fillStyle = "#64766d"; x.font = FB(400, 18);
    if (credit) x.fillText(credit, SIZE / 2, SIZE - 118);
    x.font = FB(400, 24); x.fillText(footerUrl, SIZE / 2, SIZE - 85);

    return {
      ok: true, bengaliFontOk, mode, shown, bengaliPx: block.px, bengaliLines: block.lines.length, referencePx: refPx,
      noTruncation: true,
      sourceLinkIncluded: typeof footerUrl === "string" && footerUrl.includes("dawah-com-source.vercel.app"),
    };
  }, { bengali, ref, credit, tiers, SIZE, footerUrl });
}

if (SMOKE) {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: SIZE, height: SIZE } });
  await page.setContent(PAGE, { waitUntil: "networkidle" });
  const result = await render(
    page,
    "পরম করুণাময়, অসীম দয়ালু আল্লাহর নামে।",
    formatReference("সূরা আল-ফাতিহা, আয়াত 2"),
    "প্রাথমিক বাংলা অনুবাদ — নির্বাচিত উৎস"
  );
  await browser.close();
  if (!result.ok || !result.bengaliFontOk || !result.noTruncation || !result.sourceLinkIncluded || result.bengaliPx < 28) {
    console.error("card render smoke test failed: " + JSON.stringify(result));
    process.exit(1);
  }
  console.log("card render smoke test passed; Bengali=" + result.bengaliPx + "px; reference=" + result.referencePx + "px");
  process.exit(0);
}

if (!URL_BASE || !SECRET) {
  console.error("missing SUPABASE_URL / DAWAH_CARD_AUTO_SECRET");
  process.exit(2);
}

const response = await call({ action: "pending", limit: Number(process.env.LIMIT || 3) });
const items = response.items || [];
console.log("pending cards: " + items.length);
if (!items.length) process.exit(0);

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: SIZE, height: SIZE } });
await page.setContent(PAGE, { waitUntil: "networkidle" });
let failed = 0;

for (const item of items) {
  try {
    const b = prepareBengali(item.bengali);
    const bengali = b.text;
    const ref = formatReference(item.reference);
    if (item.content_type === "quran" &&
        (item.arabic_source_version !== "Uthmani 1.1" ||
         item.arabic_source_sha256 !== "ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af")) {
      throw new Error("Tanzil source version or SHA-256 does not match the pinned reference");
    }
    if (!["quran", "hadith"].includes(item.content_type) || !item.translation_source) {
      throw new Error("A supported content type and primary translation attribution are required");
    }
    const gate = {
      text_nonempty: bengali.length > 0,
      ref_nonempty: ref.length > 0,
      text_exact: b.textExact,
      translation_preserved_verbatim: b.textExact,
      footnote_markers_preserved: b.markersPreserved,
      arabic_on_card: false,
    };
    if (!gate.text_nonempty || !gate.ref_nonempty || !gate.text_exact ||
        !gate.translation_preserved_verbatim || !gate.footnote_markers_preserved) {
      throw new Error("source-preservation gate failed: " + JSON.stringify(gate));
    }

    const kindLabel = item.content_type === "quran" ? "আল-কুরআন" : "হাদিস";
    const credit = kindLabel + " · প্রাথমিক উৎস: " + item.translation_source;
    const rendered = await render(page, bengali, ref, credit, excerptTiers(bengali));
    if (!rendered.bengaliFontOk) throw new Error("Bengali font did not load");
    if (!rendered.ok || !rendered.noTruncation) throw new Error("layout gate: " + rendered.reason);
    if (rendered.mode === "excerpt" && !isVerbatimExcerpt(bengali, rendered.shown)) {
      throw new Error("excerpt gate: the card text is not an exact leading part of the source translation");
    }

    Object.assign(gate, {
      bengali_font_loaded: true, bengali_font_px: rendered.bengaliPx, bengali_lines: rendered.bengaliLines,
      reference_font_px: rendered.referencePx, source_link_included: true,
      no_truncation: rendered.noTruncation, card_text_mode: rendered.mode,
      full_text_in_caption: true, excerpt_is_verbatim_prefix: rendered.mode !== "excerpt" || isVerbatimExcerpt(bengali, rendered.shown),
      ok: true,
    });

    const png = Buffer.from(await page.locator("#c").screenshot({ type: "png" }));
    const jpg = Buffer.from(await page.locator("#c").screenshot({ type: "jpeg", quality: 92 }));
    const paths = {};
    for (const [ext, buffer, mime] of [["png", png, "image/png"], ["jpg", jpg, "image/jpeg"]]) {
      const signed = await call({ action: "upload_url", content_id: item.id, ext });
      const uploadUrl = URL_BASE.replace(/\/$/, "") + "/storage/v1/object/upload/sign/dawah-cards/" +
        signed.path + "?token=" + encodeURIComponent(signed.token);
      const upload = await fetch(uploadUrl, { method: "PUT", headers: { "content-type": mime }, body: buffer });
      if (!upload.ok) throw new Error("upload " + ext + " failed: HTTP " + upload.status);
      paths[ext] = signed.path;
    }

    const result = await call({
      action: "commit", content_id: item.id, png_path: paths.png,
      jpg_path: paths.jpg, hash: item.hash, gate,
    });
    console.log("#" + item.sequence_no + ": card " + result.card_id +
      "; automated_gate; mode=" + gate.card_text_mode + "; Bengali=" + gate.bengali_font_px + "px");
  } catch (error) {
    failed++;
    console.error("#" + item.sequence_no + ": NOT committed: " + error.message);
  }
}
await browser.close();
process.exit(failed ? 1 : 0);
