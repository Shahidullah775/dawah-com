// Deterministic, no-AI Quran photo-card renderer.
// It preserves the source Bengali translation and its footnote markers; it never rewrites content.
import { chromium } from "playwright";
import { prepareBengali } from "./card-text.mjs";

const URL_BASE = process.env.SUPABASE_URL;
const SECRET = process.env.DAWAH_CARD_AUTO_SECRET;
if (!URL_BASE || !SECRET) {
  console.error("missing SUPABASE_URL / DAWAH_CARD_AUTO_SECRET");
  process.exit(2);
}
const API = URL_BASE.replace(/\/$/, "") + "/functions/v1/dawah-card-auto";
const MIN_PX = 34, MAX_PX = 72, SIZE = 1080;

async function call(body) {
  const r = await fetch(API, {
    method: "POST",
    headers: { "content-type": "application/json", "x-dawah-auto-secret": SECRET },
    body: JSON.stringify(body),
  });
  const t = await r.text();
  let j; try { j = JSON.parse(t); } catch { j = { raw: t }; }
  if (!r.ok) throw new Error(body.action + " " + r.status + ": " + JSON.stringify(j).slice(0, 240));
  return j;
}

const PAGE = '<!doctype html><meta charset="utf-8">' +
  '<link href="https://fonts.googleapis.com/css2?family=Hind+Siliguri:wght@400;600&display=swap" rel="stylesheet">' +
  '<body><canvas id="c" width="' + SIZE + '" height="' + SIZE + '"></canvas>';

async function render(page, text, ref) {
  return page.evaluate(async ({ text, ref, SIZE, MIN_PX, MAX_PX }) => {
    await document.fonts.load('400 40px "Hind Siliguri"', text);
    await document.fonts.load('600 34px "Hind Siliguri"', ref);
    const fontOk = document.fonts.check('400 40px "Hind Siliguri"', text) &&
      [...document.fonts].some(f => f.family.includes("Hind Siliguri") && f.status === "loaded");
    const canvas = document.getElementById("c");
    const x = canvas.getContext("2d");
    const F = (w, px) => w + " " + px + 'px "Hind Siliguri"';
    const pad = 112, W = SIZE - pad * 2, top = 225, bottom = SIZE - 225;

    x.fillStyle = "#ffffff";
    x.fillRect(0, 0, SIZE, SIZE);
    x.strokeStyle = "#1f5c46"; x.lineWidth = 7;
    x.strokeRect(28, 28, SIZE - 56, SIZE - 56);
    x.lineWidth = 2;
    x.strokeRect(48, 48, SIZE - 96, SIZE - 96);

    // Simple brand mark and wordmark at the top; website address is repeated in the footer.
    x.textAlign = "center"; x.textBaseline = "alphabetic";
    x.beginPath(); x.arc(SIZE / 2, 82, 23, 0, Math.PI * 2);
    x.fillStyle = "#1f5c46"; x.fill();
    x.fillStyle = "#ffffff"; x.font = F(600, 28);
    x.fillText("D", SIZE / 2, 92);
    x.fillStyle = "#1f5c46"; x.font = F(600, 38);
    x.fillText("DAWAH", SIZE / 2, 145);
    x.strokeStyle = "#d7e4dc"; x.lineWidth = 2;
    x.beginPath(); x.moveTo(SIZE / 2 - 95, 170); x.lineTo(SIZE / 2 + 95, 170); x.stroke();

    function wrap(px) {
      x.font = F(400, px);
      const words = text.split(" "), lines = [];
      let current = "";
      for (const word of words) {
        const candidate = current ? current + " " + word : word;
        if (x.measureText(candidate).width <= W) current = candidate;
        else {
          if (current) lines.push(current);
          current = word;
        }
      }
      if (current) lines.push(current);
      return lines.every(line => x.measureText(line).width <= W) ? lines : null;
    }

    let px = MAX_PX, lines = null, lineHeight = 0;
    for (; px >= MIN_PX; px -= 2) {
      lines = wrap(px);
      lineHeight = px * 1.62;
      if (lines && lines.length * lineHeight <= bottom - top) break;
      lines = null;
    }
    if (!lines) return { ok: false, reason: "translation_does_not_fit", fontOk };

    let refPx = 34;
    x.font = F(600, refPx);
    while (x.measureText(ref).width > W && refPx > 22) {
      refPx -= 2;
      x.font = F(600, refPx);
    }
    if (x.measureText(ref).width > W) return { ok: false, reason: "reference_does_not_fit", fontOk };

    x.fillStyle = "#1c2b24";
    x.font = F(400, px);
    const blockHeight = lines.length * lineHeight;
    const y0 = top + (bottom - top - blockHeight) / 2 + px;
    lines.forEach((line, i) => x.fillText(line, SIZE / 2, y0 + i * lineHeight));

    x.fillStyle = "#1f5c46";
    x.font = F(600, refPx);
    x.fillText(ref, SIZE / 2, SIZE - 150);

    x.fillStyle = "#64766d";
    x.font = F(400, 30);
    x.fillText("dawah.com", SIZE / 2, SIZE - 95);

    return { ok: true, fontOk, px, lines: lines.length, noTruncation: true };
  }, { text, ref, SIZE, MIN_PX, MAX_PX });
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
    const prepared = prepareBengali(item.bengali);
    const text = prepared.text;
    const ref = String(item.reference ?? "").trim();
    const gate = {
      text_nonempty: text.length > 0,
      ref_nonempty: ref.length > 0,
      text_exact: prepared.textExact,
      footnote_markers_preserved: prepared.footnoteMarkersPreserved,
      arabic_original_not_included: true,
      footnotes_available: Boolean(item.footnotes),
    };
    if (!gate.text_nonempty || !gate.ref_nonempty || !gate.text_exact || !gate.footnote_markers_preserved) {
      throw new Error("source-preservation gate failed: " + JSON.stringify(gate));
    }

    const rendered = await render(page, text, ref);
    if (!rendered.fontOk) throw new Error("Bengali font did not load");
    if (!rendered.ok || !rendered.noTruncation) throw new Error("layout gate: " + rendered.reason);

    Object.assign(gate, {
      font_loaded: true,
      font_px: rendered.px,
      lines: rendered.lines,
      no_truncation: rendered.noTruncation,
      ok: true,
    });

    const png = Buffer.from(await page.locator("#c").screenshot({ type: "png" }));
    const jpg = Buffer.from(await page.locator("#c").screenshot({ type: "jpeg", quality: 92 }));
    const paths = {};

    for (const [ext, buffer, mime] of [["png", png, "image/png"], ["jpg", jpg, "image/jpeg"]]) {
      const signed = await call({ action: "upload_url", content_id: item.id, ext });
      const uploadUrl = URL_BASE.replace(/\/$/, "") + "/storage/v1/object/upload/sign/dawah-cards/" +
        signed.path + "?token=" + encodeURIComponent(signed.token);
      const upload = await fetch(uploadUrl, {
        method: "PUT", headers: { "content-type": mime }, body: buffer,
      });
      if (!upload.ok) throw new Error("upload " + ext + " failed: HTTP " + upload.status);
      paths[ext] = signed.path;
    }

    const result = await call({
      action: "commit", content_id: item.id, png_path: paths.png,
      jpg_path: paths.jpg, hash: item.hash, gate,
    });
    console.log("#" + item.sequence_no + ": card " + result.card_id +
      "; automated_gate; font=" + gate.font_px + "px; lines=" + gate.lines);
  } catch (error) {
    failed++;
    console.error("#" + item.sequence_no + ": NOT committed: " + error.message);
  }
}
await browser.close();
process.exit(failed ? 1 : 0);
