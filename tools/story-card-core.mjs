// Story photo-card renderer core (shared by render-story-cards.mjs, previews and tests).
// The original bottom-anchored layout is kept byte-for-byte in behaviour as template "editorial_bottom";
// additional templates give visual variety while keeping the DAWAH identity (frame, Hind Siliguri, white text).
// Text is never altered: the hook and title are drawn verbatim, or the render fails (no silent truncation).
import { treatmentFor } from "../supabase/functions/_shared/image-intel.mjs";

export const SIZE = { width: 1080, height: 1350 };
export const HTML = '<!doctype html><meta charset="utf-8">' +
  '<link href="https://fonts.googleapis.com/css2?family=Hind+Siliguri:wght@400;500;600;700&display=swap" rel="stylesheet">' +
  '<canvas id="card" width="1080" height="1350"></canvas>';

/** item: {title_bn, card_hook_bn, image_mood}; opts: {template, mood} */
export async function renderStoryCard(page, item, photoDataUrl, opts = {}) {
  const template = opts.template ?? "editorial_bottom";
  const mood = opts.mood ?? item.image_mood ?? "day";
  const lang = opts.lang === "en" ? "en" : "bn";
  const treatment = treatmentFor(mood);
  return page.evaluate(async ({ item, photoDataUrl, SIZE, template, mood, treatment, lang }) => {
    const hook = String(lang === "en" ? (item.card_hook_en || item.title_en) : (item.card_hook_bn || item.title_bn) || "").trim();
    const title = String((lang === "en" ? item.title_en : item.title_bn) || "").trim();
    if (!hook) return { ok: false, reason: "story_hook_missing" };
    await document.fonts.load('600 56px "Hind Siliguri"', hook);
    await document.fonts.load('500 30px "Hind Siliguri"', title);
    const fontOk = document.fonts.check('600 56px "Hind Siliguri"', hook) &&
      [...document.fonts].some(f => f.family.includes("Hind Siliguri") && f.status === "loaded");
    if (!fontOk) return { ok: false, reason: "bengali_font_not_loaded" };

    const canvas = document.getElementById("card");
    const ctx = canvas.getContext("2d");
    ctx.clearRect(0, 0, SIZE.width, SIZE.height);
    // record every drawn string so geometry can be verified (no clipping / overlap)
    const drawn = [];
    const origFill = ctx.__origFill ?? (ctx.__origFill = ctx.fillText.bind(ctx));
    ctx.fillText = (t, x, y, mw) => {
      const w = ctx.measureText(t).width, a = ctx.textAlign;
      const left = a === "center" ? x - w / 2 : a === "right" ? x - w : x;
      drawn.push({ text: t, left, right: left + w, y, size: parseInt(/(\d+)px/.exec(ctx.font)?.[1] ?? "0", 10) });
      return origFill(t, x, y, mw);
    };

    const image = new Image();
    image.src = photoDataUrl;
    await image.decode();
    const scale = Math.max(SIZE.width / image.width, SIZE.height / image.height);
    const sw = SIZE.width / scale, sh = SIZE.height / scale;
    const sx = (image.width - sw) / 2, sy = (image.height - sh) / 2;
    ctx.drawImage(image, sx, sy, sw, sh, 0, 0, SIZE.width, SIZE.height);

    const W = SIZE.width, H = SIZE.height, pad = 112;
    // ---- scrim per template (mood-aware colours come from the shared treatment table)
    if (template === "editorial_top") {
      const g = ctx.createLinearGradient(0, 0, 0, H);
      g.addColorStop(0, treatment.scrimBottom); g.addColorStop(0.5, treatment.scrimMid); g.addColorStop(1, treatment.scrimTop);
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    } else if (template === "centered_veil") {
      ctx.fillStyle = treatment.scrimMid; ctx.fillRect(0, 0, W, H);
      const g = ctx.createRadialGradient(W / 2, H / 2, 120, W / 2, H / 2, H * 0.72);
      g.addColorStop(0, treatment.scrimBottom); g.addColorStop(1, treatment.scrimTop);
      ctx.globalAlpha = 0.92; ctx.fillStyle = g; ctx.fillRect(0, 0, W, H); ctx.globalAlpha = 1;
    } else if (template === "left_rail") {
      const g = ctx.createLinearGradient(0, 0, W, 0);
      g.addColorStop(0, treatment.scrimBottom); g.addColorStop(0.62, treatment.scrimMid); g.addColorStop(1, treatment.scrimTop);
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    } else {
      const g = ctx.createLinearGradient(0, 0, 0, H);
      g.addColorStop(0, treatment.scrimTop); g.addColorStop(0.42, treatment.scrimMid); g.addColorStop(1, treatment.scrimBottom);
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    }
    if (treatment.tint !== "rgba(0,0,0,0)") { ctx.fillStyle = treatment.tint; ctx.fillRect(0, 0, W, H); }
    if (treatment.vignette > 0.15) {
      const v = ctx.createRadialGradient(W / 2, H / 2, H * 0.35, W / 2, H / 2, H * 0.8);
      v.addColorStop(0, "rgba(0,0,0,0)"); v.addColorStop(1, `rgba(0,0,0,${treatment.vignette})`);
      ctx.fillStyle = v; ctx.fillRect(0, 0, W, H);
    }

    ctx.strokeStyle = "rgba(255,255,255,0.62)"; ctx.lineWidth = 2;
    ctx.strokeRect(42, 42, W - 84, H - 84);
    ctx.textBaseline = "alphabetic"; ctx.direction = "ltr";

    const leftAlign = template === "left_rail";
    ctx.textAlign = leftAlign ? "left" : "center";
    const anchorX = leftAlign ? pad : W / 2;
    const maxW = leftAlign ? 660 : W - pad * 2;

    function wrap(text, font, maxWidth) {
      ctx.font = font;
      const ws = text.split(/\s+/), lines = []; let line = "";
      for (const word of ws) {
        const next = line ? line + " " + word : word;
        if (ctx.measureText(next).width <= maxWidth) line = next;
        else { if (line) lines.push(line); line = word; }
      }
      if (line) lines.push(line);
      return lines;
    }
    const maxLines = leftAlign ? 6 : 4;
    const maxBlock = leftAlign ? 420 : 220;
    let fontSize = 56, lines = [];
    while (fontSize >= 36) {
      lines = wrap(hook, `600 ${fontSize}px "Hind Siliguri"`, maxW);
      if (lines.length <= maxLines && lines.length * fontSize * 1.32 <= maxBlock) break;
      fontSize -= 2;
    }
    if (!lines.length || lines.length > maxLines || fontSize < 36) return { ok: false, reason: "story_hook_does_not_fit" };
    const lineHeight = fontSize * 1.32;
    const blockH = lines.length * lineHeight;

    // vertical placement per template
    let hookTop, titleY, labelY, brandY;
    if (template === "editorial_top") { hookTop = 190 + (220 - blockH) / 2; labelY = 150; titleY = 190 + 220 + 70; brandY = H - 90; }
    else if (template === "centered_veil") { hookTop = (H - blockH) / 2 - 20; labelY = hookTop - 70; titleY = hookTop + blockH + 70; brandY = H - 90; }
    else if (template === "left_rail") { hookTop = 780 + (420 - blockH) / 2 - 120; labelY = hookTop - 60; titleY = hookTop + blockH + 70; brandY = H - 90; }
    else { hookTop = 950 + (220 - blockH) / 2; labelY = 920; titleY = 1230; brandY = 1292; }

    ctx.fillStyle = "rgba(255,255,255,0.9)";
    ctx.font = '500 26px "Hind Siliguri"';
    ctx.fillText(lang === "en" ? "ISLAMIC STORY" : "ইসলামিক গল্প", anchorX, labelY);
    if (leftAlign) { ctx.fillStyle = "rgba(255,255,255,0.8)"; ctx.fillRect(pad - 28, hookTop, 4, blockH); ctx.fillStyle = "rgba(255,255,255,0.9)"; }

    ctx.font = `600 ${fontSize}px "Hind Siliguri"`;
    ctx.fillStyle = "#ffffff"; ctx.shadowColor = "rgba(0,0,0,0.3)"; ctx.shadowBlur = 12;
    lines.forEach((l, i) => ctx.fillText(l, anchorX, hookTop + fontSize + i * lineHeight));
    ctx.shadowBlur = 0;

    ctx.fillStyle = "rgba(255,255,255,0.86)";
    let titleSize = 22;
    ctx.font = `500 ${titleSize}px "Hind Siliguri"`;
    while (titleSize > 16 && ctx.measureText(title).width > maxW) { titleSize -= 1; ctx.font = `500 ${titleSize}px "Hind Siliguri"`; }
    if (ctx.measureText(title).width > maxW) return { ok: false, reason: "story_title_does_not_fit" };
    ctx.fillText(title, anchorX, titleY);
    ctx.fillStyle = "rgba(255,255,255,0.9)"; ctx.font = '600 22px "Hind Siliguri"';
    ctx.fillText("DAWAH.COM", anchorX, brandY);

    // geometry validation: everything inside the frame, hook block does not collide with title/brand
    const inset = 56;
    const outside = drawn.filter((d) => d.left < inset || d.right > W - inset || d.y > H - inset || d.y < inset);
    if (outside.length) return { ok: false, reason: "text_outside_frame:" + outside[0].text.slice(0, 20) };
    const hookBottom = hookTop + fontSize + (lines.length - 1) * lineHeight + fontSize * 0.35;
    const hookTopY = hookTop;
    const overlaps = [titleY - 22, brandY - 22, labelY - 26].some((top, i) => {
      const bottom = [titleY + 6, brandY + 6, labelY + 8][i];
      return !(bottom < hookTopY || top > hookBottom);
    });
    if (overlaps) return { ok: false, reason: "text_blocks_overlap" };

    return { ok: true, fontOk, hookLines: lines.length, hookFontPx: fontSize, noTruncation: true, template, mood, hookText: lines, drawn: drawn.map((d) => d.text) };
  }, { item, photoDataUrl, SIZE, template, mood, treatment, lang });
}
