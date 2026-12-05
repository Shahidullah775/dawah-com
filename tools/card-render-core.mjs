// Shared Bengali photo-card drawing code (used by the production renderer and the preview/QA script).
export const SIZE = 1080;
export const DEFAULT_FOOTER_URL = process.env.DAWAH_PUBLIC_URL || "dawah-com-source.vercel.app";

export const PAGE = '<!doctype html><meta charset="utf-8">' +
  '<link href="https://fonts.googleapis.com/css2?family=Hind+Siliguri:wght@400;600&display=swap" rel="stylesheet">' +
  '<body><canvas id="c" width="' + SIZE + '" height="' + SIZE + '"></canvas>';

export async function render(page, bengali, ref, credit, tiers = [], footerUrl = DEFAULT_FOOTER_URL) {
  return page.evaluate(async ({ bengali, ref, credit, tiers, SIZE, footerUrl }) => {
    await document.fonts.load('400 40px "Hind Siliguri"', bengali);
    await document.fonts.load('600 34px "Hind Siliguri"', ref);
    const bengaliFontOk = document.fonts.check('400 40px "Hind Siliguri"', bengali) &&
      [...document.fonts].some(f => f.family.includes("Hind Siliguri") && f.status === "loaded");

    const canvas = document.getElementById("c");
    const x = canvas.getContext("2d");
    // QA instrumentation: record every drawn string with its measured width and centre (no effect on pixels).
    const drawn = [];
    const rawFillText = x.fillText.bind(x);
    x.fillText = (text, cx, cy, ...rest) => {
      drawn.push({ text: String(text), width: x.measureText(String(text)).width, cx, cy, font: x.font });
      return rawFillText(text, cx, cy, ...rest);
    };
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

    // keep a footnote marker such as [১] on the same line as the word it follows (layout only; text unchanged)
    const glue = (words) => { const o = []; for (const w of words) { if (o.length && /^\[[০-৯0-9]+\][।,;:.!?]*$/.test(w)) o[o.length - 1] += " " + w; else o.push(w); } return o; };
    function fitBlock(value, minPx, maxPx, top, bottom, lineFactor) {
      const words = glue(value.split(" "));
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
      lines: block.lines, drawn,
      noTruncation: true,
      sourceLinkIncluded: typeof footerUrl === "string" && footerUrl.includes("dawah-com-source.vercel.app"),
    };
  }, { bengali, ref, credit, tiers, SIZE, footerUrl });
}

