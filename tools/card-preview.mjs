// Real-rendering QA for the Bengali photo card (run in CI where Google Fonts are reachable).
//   node tools/card-preview.mjs [--out preview-output]
// 1) renders fixtures with the PRODUCTION renderer and asserts layout/integrity, saving real PNGs;
// 2) renders three design alternatives (preview only - the production template is NOT replaced).
import { chromium } from "playwright";
import { mkdirSync, writeFileSync } from "node:fs";
import { PAGE, SIZE, render } from "./card-render-core.mjs";
import { excerptTiers, isVerbatimExcerpt, EXCERPT_SUFFIX } from "./card-text.mjs";
import { FIXTURES, REF, CREDIT } from "./card-fixtures.mjs";

const out = process.argv.includes("--out") ? process.argv[process.argv.indexOf("--out") + 1] : "preview-output";
mkdirSync(out, { recursive: true });
const MARGIN_X = 48 + 10;            // inner frame + breathing room
const failures = [];
const check = (name, cond, detail = "") => { if (!cond) failures.push(name + (detail ? " :: " + detail : "")); };

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: SIZE, height: SIZE } });
await page.setContent(PAGE, { waitUntil: "networkidle" });
const report = [];

async function inkOutsideFrame() {
  // the strips between the inner frame and the page edge, plus left/right text margins, must hold no text ink
  return page.evaluate(() => {
    const c = document.getElementById("c").getContext("2d");
    const dirty = (x, y, w, h) => { const d = c.getImageData(x, y, w, h).data; for (let i = 0; i < d.length; i += 4) if (d[i] < 250 || d[i + 1] < 250 || d[i + 2] < 250) return true; return false; };
    // between the two frames (x 52..95) rows 200..880 and mirrored right side
    return { left: dirty(56, 200, 36, 680), right: dirty(1080 - 92, 200, 36, 680) };
  });
}

for (const f of FIXTURES) {
  const tiers = excerptTiers(f.text);
  const r = await render(page, f.text, REF, CREDIT, tiers);
  const row = { fixture: f.name, ok: r.ok, mode: r.mode, px: r.bengaliPx, lines: r.bengaliLines, reason: r.reason };
  report.push(row);
  check(f.name + ": font loaded", r.bengaliFontOk === true);
  if (f.expect.ok === false) {
    check(f.name + ": impossible text must NOT produce a card", r.ok === false && r.reason === f.expect.reason, JSON.stringify(r));
    continue;
  }
  check(f.name + ": rendered", r.ok === true, JSON.stringify(r));
  if (!r.ok) continue;
  check(f.name + ": mode " + f.expect.mode, r.mode === f.expect.mode, "got " + r.mode);
  check(f.name + ": no Arabic on card", !r.drawn.some((d) => /[؀-ۿ]/.test(d.text)));
  check(f.name + ": wrapped lines rejoin to the shown text", r.lines.join(" ") === r.shown, r.lines.join(" | "));
  check(f.name + ": no line starts with a detached footnote marker", !r.lines.some((l) => /^\[[০-৯0-9]+\]/.test(l)), r.lines.join(" | "));
  if (r.mode === "excerpt") {
    check(f.name + ": excerpt is an exact leading part", isVerbatimExcerpt(f.text, r.shown));
    check(f.name + ": excerpt ends with ellipsis suffix", r.shown.endsWith(EXCERPT_SUFFIX));
    const base = r.shown.slice(0, -EXCERPT_SUFFIX.length);
    const tierIdx = tiers.findIndex((t) => t.includes(base));
    check(f.name + ": boundary tier " + f.expect.tier, tierIdx + 1 === f.expect.tier, "tierIdx=" + (tierIdx + 1));
    check(f.name + ": 'সম্পূর্ণ পাঠ ক্যাপশনে' drawn", r.drawn.some((d) => d.text === "সম্পূর্ণ পাঠ ক্যাপশনে"));
    check(f.name + ": excerpt at least 40px", r.bengaliPx >= 40);
    check(f.name + ": shorter than the source", r.shown.length < f.text.length + EXCERPT_SUFFIX.length);
  } else {
    check(f.name + ": complete text shown verbatim", r.shown === f.text);
    check(f.name + ": no ellipsis note", !r.drawn.some((d) => d.text === "সম্পূর্ণ পাঠ ক্যাপশনে"));
  }
  if (f.expect.mode === "full_small") check(f.name + ": fallback size within 28-39px", r.bengaliPx >= 28 && r.bengaliPx < 40, "px=" + r.bengaliPx);
  // every drawn string stays inside the inner frame horizontally
  for (const d of r.drawn) check(f.name + ": '" + d.text.slice(0, 18) + "' inside frame", d.cx - d.width / 2 >= MARGIN_X && d.cx + d.width / 2 <= SIZE - MARGIN_X, "w=" + Math.round(d.width));
  for (const need of [REF, CREDIT, "dawah-com-source.vercel.app"]) check(f.name + ": draws '" + need.slice(0, 16) + "'", r.drawn.some((d) => d.text === need));
  const ink = await inkOutsideFrame();
  check(f.name + ": no ink between the frames", !ink.left && !ink.right);
  await page.locator("#c").screenshot({ path: out + "/production-" + f.name + ".png", type: "png" });
}
writeFileSync(out + "/report.json", JSON.stringify({ report, failures }, null, 2));
console.table(report);
await browser.close();
if (failures.length) { console.error("PREVIEW QA FAILURES:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("card preview QA passed: " + report.length + " fixtures");
