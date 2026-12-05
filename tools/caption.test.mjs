// Verifies the REAL caption-building code of the dawah-card-for-post edge function (extracted from its source),
// so "full text is in the caption" is proven on the actual payload logic, not assumed.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { formatReference } from "./card-text.mjs";

const src = readFileSync(new URL("../supabase/functions/dawah-card-for-post/index.ts", import.meta.url), "utf8");
const start = src.indexOf("  const reference = formatReference(");
const endMarker = '.filter(Boolean).join("\\n\\n");';
const end = src.indexOf(endMarker, start);
assert.ok(start > 0 && end > start, "caption block markers not found in dawah-card-for-post/index.ts");
const block = src.slice(start, end + endMarker.length)
  .replace(/return out\(\{ has_card: false, error: "caption_source_fields_missing" \}, 409\);/, 'return { error: "caption_source_fields_missing" };');
const build = new Function("formatReference", "data", block + "\n  return { caption };");

const BN = "প্রথম বাক্য শেষ হলো [১]। দ্বিতীয় বাক্য কমা সহ, আরও কিছু আছে [২]। তৃতীয় বাক্য।";
const AR = "نص عربي كامل للاختبار";

test("Quran caption contains the complete Bengali text, reference and credit; no Arabic", () => {
  const r = build(formatReference, { content_type: "quran", bengali: "  " + BN + "  ", reference: "সূরা নমুনা, আয়াত 5", translation_source: "নমুনা উৎস", arabic: AR });
  assert.equal(r.caption, BN + "\n\nসূরা নমুনা · আয়াত ৫\n\nপ্রাথমিক অনুবাদের উৎস: নমুনা উৎস");
  assert.ok(r.caption.includes(BN));
  assert.ok(!r.caption.includes(AR));
});

test("Hadith caption is complete Arabic, then complete Bengali, then the reference", () => {
  const r = build(formatReference, { content_type: "hadith", bengali: BN, arabic: AR, reference: "সহিহ নমুনা, হাদিস 3" });
  assert.equal(r.caption, [AR, BN, "সহিহ নমুনা, হাদিস ৩"].join("\n\n"));
});

test("missing required caption fields are refused instead of publishing a partial caption", () => {
  assert.equal(build(formatReference, { content_type: "hadith", bengali: BN, arabic: "", reference: "র" }).error, "caption_source_fields_missing");
  assert.equal(build(formatReference, { content_type: "quran", bengali: "", reference: "র" }).error, "caption_source_fields_missing");
});

test("a very long translation is carried completely (no truncation in the caption)", () => {
  const long = Array.from({ length: 80 }, (_, i) => "বাক্য নম্বর " + i + " এখানে শেষ হলো।").join(" ");
  const r = build(formatReference, { content_type: "quran", bengali: long, reference: "র", translation_source: "" });
  assert.ok(r.caption.startsWith(long));
});
