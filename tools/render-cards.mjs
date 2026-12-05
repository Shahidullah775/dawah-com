// Deterministic, no-AI Quran/Hadith card renderer.
// The selected Bengali source translation is printed verbatim, including markers and punctuation.
// Arabic matn and source links are kept in the caption/comments, not in the Bengali card text.
import { chromium } from "playwright";
import { prepareBengali, formatReference, excerptTiers, isVerbatimExcerpt } from "./card-text.mjs";
import { PAGE, SIZE, render } from "./card-render-core.mjs";

const URL_BASE = process.env.SUPABASE_URL;
const SECRET = process.env.DAWAH_CARD_AUTO_SECRET;
const API = URL_BASE ? URL_BASE.replace(/\/$/, "") + "/functions/v1/dawah-card-auto" : "";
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
      excerpt_is_verbatim_prefix: rendered.mode !== "excerpt" || isVerbatimExcerpt(bengali, rendered.shown),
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
