// Design ALTERNATIVES for preview only (the production template is untouched). Same palette/typography as DAWAH.
//   node tools/card-variants.mjs [--out preview-output]
import { chromium } from "playwright";
import { mkdirSync } from "node:fs";
import { PAGE, SIZE, render } from "./card-render-core.mjs";
import { excerptTiers, EXCERPT_SUFFIX } from "./card-text.mjs";
import { FIXTURES, REF, CREDIT } from "./card-fixtures.mjs";

const out = process.argv.includes("--out") ? process.argv[process.argv.indexOf("--out") + 1] : "preview-output";
mkdirSync(out, { recursive: true });
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: SIZE, height: SIZE } });
await page.setContent(PAGE, { waitUntil: "networkidle" });

async function variant(kind, text, excerpt, ref, credit) {
  return page.evaluate(async ({ kind, text, excerpt, ref, credit, SIZE }) => {
    await document.fonts.load('400 40px "Hind Siliguri"', text); await document.fonts.load('600 40px "Hind Siliguri"', ref);
    const c = document.getElementById("c"), x = c.getContext("2d");
    const F = (w, px) => w + " " + px + 'px "Hind Siliguri"';
    const GREEN = "#1f5c46", INK = "#1c2b24", MUTED = "#5b6d64";
    const glue = (words) => { const o = []; for (const w of words) { if (o.length && /^\[[০-৯0-9]+\][।,;:.!?]*$/.test(w)) o[o.length - 1] += " " + w; else o.push(w); } return o; };
    function fit(value, W, minPx, maxPx, maxH, lh, align) {
      const words = glue(value.split(" "));
      for (let px = maxPx; px >= minPx; px -= 2) {
        x.font = F(400, px); const lines = []; let cur = "";
        for (const w of words) { const t = cur ? cur + " " + w : w; if (x.measureText(t).width <= W) cur = t; else { if (cur) lines.push(cur); cur = w; } }
        if (cur) lines.push(cur);
        if (lines.every((l) => x.measureText(l).width <= W) && lines.length * px * lh <= maxH) return { lines, px, lh: px * lh };
      }
      return null;
    }
    x.fillStyle = "#fff"; x.fillRect(0, 0, SIZE, SIZE); x.textBaseline = "alphabetic"; x.direction = "ltr";
    let blk, y0;
    if (kind === "A-clean-editorial") {
      // thin single frame, left-aligned reading column with a green accent rule, quiet wordmark
      x.fillStyle = "#f6f3ea"; x.fillRect(0, 0, SIZE, SIZE); x.fillStyle = "#fff"; x.fillRect(40, 40, SIZE - 80, SIZE - 80);
      x.fillStyle = GREEN; x.fillRect(110, 150, 6, 640);
      x.textAlign = "left"; x.font = F(600, 30); x.fillText("DAWAH", 110, 118);
      blk = fit(text, 800, 40, 60, 620, 1.6); x.fillStyle = INK; x.font = F(400, blk.px);
      const h = blk.lines.length * blk.lh; y0 = 150 + (640 - h) / 2 + blk.px;
      blk.lines.forEach((l, i) => x.fillText(l, 150, y0 + i * blk.lh));
      x.fillStyle = GREEN; x.font = F(600, 40); x.fillText(ref, 150, 870);
      x.fillStyle = MUTED; x.font = F(400, 26); x.fillText(credit, 150, 930); x.fillText("dawah-com-source.vercel.app", 150, 975);
      if (excerpt) { x.fillStyle = GREEN; x.font = F(600, 26); x.fillText("সম্পূর্ণ পাঠ ক্যাপশনে →", 150, 820); }
    } else if (kind === "B-long-excerpt-focused") {
      // maximum reading area: slim top bar, tinted text panel, call-out pill for the caption pointer
      x.fillStyle = GREEN; x.fillRect(0, 0, SIZE, 92); x.textAlign = "left"; x.fillStyle = "#fff"; x.font = F(600, 34); x.fillText("DAWAH", 60, 62);
      x.textAlign = "right"; x.font = F(400, 26); x.fillText(ref, SIZE - 60, 60);
      x.fillStyle = "#f4f8f5"; x.fillRect(40, 130, SIZE - 80, 700);
      x.textAlign = "center"; blk = fit(text, SIZE - 200, 38, 60, 640, 1.55); x.fillStyle = INK; x.font = F(400, blk.px);
      const h = blk.lines.length * blk.lh; y0 = 130 + (700 - h) / 2 + blk.px;
      blk.lines.forEach((l, i) => x.fillText(l, SIZE / 2, y0 + i * blk.lh));
      if (excerpt) { x.fillStyle = GREEN; const pw = 360, ph = 56; x.beginPath(); x.roundRect(SIZE / 2 - pw / 2, 860, pw, ph, 28); x.fill(); x.fillStyle = "#fff"; x.font = F(600, 28); x.fillText("সম্পূর্ণ পাঠ ক্যাপশনে", SIZE / 2, 898); }
      x.fillStyle = MUTED; x.font = F(400, 26); x.fillText(credit, SIZE / 2, 975); x.fillText("dawah-com-source.vercel.app", SIZE / 2, 1018);
    } else {
      // C balanced typography: large quote mark, generous whitespace, clear size hierarchy
      x.fillStyle = "#fbfaf6"; x.fillRect(0, 0, SIZE, SIZE);
      x.textAlign = "center"; x.fillStyle = "#cfe0d5"; x.font = F(600, 220); x.fillText("“", SIZE / 2, 250);
      blk = fit(text, SIZE - 260, 40, 62, 520, 1.62); x.fillStyle = INK; x.font = F(400, blk.px);
      const h = blk.lines.length * blk.lh; y0 = 290 + (520 - h) / 2 + blk.px;
      blk.lines.forEach((l, i) => x.fillText(l, SIZE / 2, y0 + i * blk.lh));
      x.strokeStyle = GREEN; x.lineWidth = 3; x.beginPath(); x.moveTo(SIZE / 2 - 60, 850); x.lineTo(SIZE / 2 + 60, 850); x.stroke();
      x.fillStyle = GREEN; x.font = F(600, 44); x.fillText(ref, SIZE / 2, 920);
      x.fillStyle = MUTED; x.font = F(400, 26); x.fillText(excerpt ? "সম্পূর্ণ পাঠ ক্যাপশনে  ·  " + credit : credit, SIZE / 2, 975); x.fillText("DAWAH · dawah-com-source.vercel.app", SIZE / 2, 1020);
    }
    return { px: blk ? blk.px : null, lines: blk ? blk.lines.length : null, fits: !!blk };
  }, { kind, text, excerpt, ref, credit, SIZE });
}

const pick = (name) => FIXTURES.find((f) => f.name === name);
const results = [];
for (const [label, fx] of [["short", pick("short")], ["long", pick("long-sentences")]]) {
  let text = fx.text, excerpt = false;
  if (label === "long") {
    const r = await render(page, fx.text, REF, CREDIT, excerptTiers(fx.text));   // same excerpt choice as production
    text = r.shown; excerpt = r.mode === "excerpt";
  }
  for (const kind of ["A-clean-editorial", "B-long-excerpt-focused", "C-balanced-typography"]) {
    const r = await variant(kind, text, excerpt, REF, CREDIT);
    results.push({ kind, label, ...r });
    if (!r.fits) { console.error("variant does not fit", kind, label); process.exitCode = 1; continue; }
    await page.locator("#c").screenshot({ path: out + "/variant-" + kind + "-" + label + ".png", type: "png" });
  }
}
console.table(results);
await browser.close();
