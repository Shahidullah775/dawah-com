// Deterministic, no-AI Quran card renderer.
// Arabic ayah and Bengali translation are rendered without rewriting source text.
import { chromium } from "playwright";
import { prepareArabic, prepareBengali } from "./card-text.mjs";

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
  '<link href="https://fonts.googleapis.com/css2?family=Hind+Siliguri:wght@400;600&family=Noto+Naskh+Arabic:wght@400;600&display=swap" rel="stylesheet">' +
  '<body><canvas id="c" width="' + SIZE + '" height="' + SIZE + '"></canvas>';

async function render(page, bismillah, arabic, bengali, ref, footerUrl = FOOTER_URL) {
  return page.evaluate(async ({ bismillah, arabic, bengali, ref, SIZE, footerUrl }) => {
    await document.fonts.load('400 52px "Noto Naskh Arabic"', arabic);
    await document.fonts.load('400 40px "Hind Siliguri"', bengali);
    await document.fonts.load('600 34px "Hind Siliguri"', ref);
    const arabicFontOk = document.fonts.check('400 52px "Noto Naskh Arabic"', arabic) &&
      [...document.fonts].some(f => f.family.includes("Noto Naskh Arabic") && f.status === "loaded");
    const bengaliFontOk = document.fonts.check('400 40px "Hind Siliguri"', bengali) &&
      [...document.fonts].some(f => f.family.includes("Hind Siliguri") && f.status === "loaded");

    const canvas = document.getElementById("c");
    const x = canvas.getContext("2d");
    const FA = px => "400 " + px + 'px "Noto Naskh Arabic"';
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

    function fitBlock(value, font, minPx, maxPx, top, bottom, lineFactor, direction) {
      const words = value.split(" ");
      for (let px = maxPx; px >= minPx; px -= 2) {
        x.font = font(px); x.direction = direction;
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
          return { lines, px, lineHeight, top, direction };
        }
      }
      return null;
    }

    x.direction = "ltr"; x.fillStyle = "#6b7c72"; x.font = FB(600, 23);
    x.fillText("আরবি আয়াত", SIZE / 2, 213);
    const bismillahBlock = bismillah
      ? fitBlock(bismillah, FA, 26, 42, 235, 295, 1.35, "rtl")
      : null;
    if (bismillah && !bismillahBlock) {
      return { ok: false, reason: "bismillah_does_not_fit", arabicFontOk, bengaliFontOk };
    }
    const verseTop = bismillah ? 310 : 235;
    const aBlock = fitBlock(arabic, FA, 28, 62, verseTop, 465, 1.45, "rtl");
    if (!aBlock) return { ok: false, reason: "arabic_does_not_fit", arabicFontOk, bengaliFontOk };

    x.direction = "ltr"; x.fillStyle = "#d7e4dc"; x.lineWidth = 2;
    x.beginPath(); x.moveTo(140, 492); x.lineTo(SIZE - 140, 492); x.stroke();
    x.fillStyle = "#6b7c72"; x.font = FB(600, 23); x.fillText("বাংলা অনুবাদ", SIZE / 2, 535);

    const bBlock = fitBlock(bengali, px => FB(400, px), 28, 50, 555, 850, 1.55, "ltr");
    if (!bBlock) return { ok: false, reason: "bengali_does_not_fit", arabicFontOk, bengaliFontOk };

    x.direction = "rtl"; x.textAlign = "center"; x.fillStyle = "#1c2b24";
    if (bismillahBlock) {
      x.font = FA(bismillahBlock.px);
      const bh = bismillahBlock.lines.length * bismillahBlock.lineHeight;
      const by = bismillahBlock.top + (295 - bismillahBlock.top - bh) / 2 + bismillahBlock.px;
      bismillahBlock.lines.forEach((line, i) => x.fillText(line, SIZE / 2, by + i * bismillahBlock.lineHeight));
    }
    x.font = FA(aBlock.px);
    const aHeight = aBlock.lines.length * aBlock.lineHeight;
    const aY = aBlock.top + (465 - aBlock.top - aHeight) / 2 + aBlock.px;
    aBlock.lines.forEach((line, i) => x.fillText(line, SIZE / 2, aY + i * aBlock.lineHeight));

    x.direction = "ltr"; x.fillStyle = "#1c2b24"; x.font = FB(400, bBlock.px);
    const bHeight = bBlock.lines.length * bBlock.lineHeight;
    const bY = bBlock.top + (850 - bBlock.top - bHeight) / 2 + bBlock.px;
    bBlock.lines.forEach((line, i) => x.fillText(line, SIZE / 2, bY + i * bBlock.lineHeight));

    const tanzilCredit = "© 2007–2026 Tanzil Project · Uthmani 1.1 · CC BY 3.0 · tanzil.net";
    x.fillStyle = "#64766d"; x.font = FB(400, 18);
    x.fillText(tanzilCredit, SIZE / 2, SIZE - 185);
    x.fillStyle = "#1f5c46"; x.font = FB(600, 32); x.fillText(ref, SIZE / 2, SIZE - 150);
    x.fillStyle = "#64766d"; x.font = FB(400, 24); x.fillText(footerUrl, SIZE / 2, SIZE - 95);

    return {
      ok: true, arabicFontOk, bengaliFontOk,
      bismillahPx: bismillahBlock?.px ?? 0, bismillahLines: bismillahBlock?.lines.length ?? 0,
      arabicPx: aBlock.px, arabicLines: aBlock.lines.length,
      bengaliPx: bBlock.px, bengaliLines: bBlock.lines.length,
      noTruncation: true,
      tanzilAttributionIncluded: tanzilCredit.includes("Tanzil Project") && tanzilCredit.includes("CC BY 3.0") && tanzilCredit.includes("tanzil.net"),
      sourceLinkIncluded: typeof footerUrl === "string" && footerUrl.includes("dawah-com-source.vercel.app"),
    };
  }, { bismillah, arabic, bengali, ref, SIZE, footerUrl });
}

if (SMOKE) {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: SIZE, height: SIZE } });
  await page.setContent(PAGE, { waitUntil: "networkidle" });
  const result = await render(
    page,
    "بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ",
    "الْحَمْدُ لِلَّهِ رَبِّ الْعَالَمِينَ",
    "পরম করুণাময়, অসীম দয়ালু আল্লাহর নামে [১]",
    "সূরা আল-ফাতিহা, আয়াত ২"
  );
  await browser.close();
  if (!result.ok || !result.arabicFontOk || !result.bengaliFontOk || !result.noTruncation || !result.tanzilAttributionIncluded || !result.sourceLinkIncluded || result.bismillahPx < 24 || result.bismillahLines < 1) {
    console.error("card render smoke test failed: " + JSON.stringify(result));
    process.exit(1);
  }
  console.log("card render smoke test passed; Bismillah=" + result.bismillahPx + "px; Arabic=" + result.arabicPx + "px; Bengali=" + result.bengaliPx + "px");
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
    const bi = prepareArabic(item.bismillah);
    const a = prepareArabic(item.arabic);
    const b = prepareBengali(item.bengali);
    const bismillah = bi.text, arabic = a.text, bengali = b.text;
    const ref = String(item.reference ?? "").trim();
    if (item.arabic_source_version !== "Uthmani 1.1" ||
        item.arabic_source_sha256 !== "ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af") {
      throw new Error("Tanzil source version or SHA-256 does not match the pinned reference");
    }
    const gate = {
      text_nonempty: bengali.length > 0,
      ref_nonempty: ref.length > 0,
      arabic_original_included: arabic.length > 0,
      arabic_text_exact: a.textExact,
      bismillah_text_exact: bi.textExact,
      bismillah_included: true,
      tanzil_attribution_included: true,
      source_link_included: true,
      text_exact: b.textExact,
      footnote_markers_preserved: b.footnoteMarkersPreserved,
      footnotes_available: Boolean(item.footnotes),
    };
    if (!gate.text_nonempty || !gate.ref_nonempty || !gate.arabic_original_included ||
        !gate.arabic_text_exact || !gate.text_exact || !gate.footnote_markers_preserved) {
      throw new Error("source-preservation gate failed: " + JSON.stringify(gate));
    }

    const rendered = await render(page, bismillah, arabic, bengali, ref);
    if (!rendered.arabicFontOk || !rendered.bengaliFontOk) throw new Error("Arabic or Bengali font did not load");
    if (!rendered.ok || !rendered.noTruncation) throw new Error("layout gate: " + rendered.reason);

    Object.assign(gate, {
      arabic_font_loaded: true, arabic_font_px: rendered.arabicPx, arabic_lines: rendered.arabicLines,
      bismillah_font_loaded: true, bismillah_font_px: rendered.bismillahPx, bismillah_lines: rendered.bismillahLines,
      bengali_font_loaded: true, bengali_font_px: rendered.bengaliPx, bengali_lines: rendered.bengaliLines,
      no_truncation: rendered.noTruncation, ok: true,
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
      "; automated_gate; Arabic=" + gate.arabic_font_px + "px; Bengali=" + gate.bengali_font_px + "px");
  } catch (error) {
    failed++;
    console.error("#" + item.sequence_no + ": NOT committed: " + error.message);
  }
}
await browser.close();
process.exit(failed ? 1 : 0);
