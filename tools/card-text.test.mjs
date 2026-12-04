import test from "node:test";
import assert from "node:assert/strict";
import { prepareBengali, cleanBengaliForDisplay, formatReference, excerptTiers, isVerbatimExcerpt, EXCERPT_SUFFIX } from "./card-text.mjs";

test("preserves Bengali translation and footnote markers exactly", () => {
  const source = "আমরা শুধু আপনারই ‘ইবাদাত [১] করি [২], এবং";
  const r = prepareBengali(source);
  assert.equal(r.text, source);
  assert.equal(r.textExact, true);
  assert.equal(r.markersPreserved, true);
  assert.equal(cleanBengaliForDisplay(source), source);
});

test("preserves leading source numbering and punctuation", () => {
  const source = "১. আলিফ- লাম- মিম [1],";
  assert.equal(cleanBengaliForDisplay(source), source);
  assert.equal(prepareBengali(source).text, source);
});

test("preserves original spacing and line breaks", () => {
  const source = "একটি  বাক্য\nদ্বিতীয় বাক্য [৩]!";
  assert.equal(cleanBengaliForDisplay(source), source);
});

test("preserves brackets even when they contain footnote text", () => {
  const source = "টেক্সট [টীকা] এখানে";
  assert.equal(prepareBengali(source).text, source);
});

test("preserves a short Tafhimul Quran translation exactly", () => {
  const source = "বিচার দিনের মালিক।";
  const r = prepareBengali(source);
  assert.equal(r.text, source);
  assert.equal(r.textExact, true);
});

test("formats the reference with Bengali digits and a dot separator", () => {
  assert.equal(formatReference("সূরা আল-ফাতেহা, আয়াত 3"), "সূরা আল-ফাতেহা · আয়াত ৩");
  assert.equal(formatReference("সূরা আল-বাকারা, আয়াত ২৫৫"), "সূরা আল-বাকারা · আয়াত ২৫৫");
});

test("excerpt candidates are exact prefixes, longest first, sentence boundaries first", () => {
  const src = "প্রথম বাক্য এখানে শেষ হলো। দ্বিতীয় বাক্য কমা সহ, আরও কিছু আছে। তৃতীয় বাক্য শেষ";
  const [sent, semi, comma] = excerptTiers(src);
  assert.deepEqual(sent, ["প্রথম বাক্য এখানে শেষ হলো। দ্বিতীয় বাক্য কমা সহ, আরও কিছু আছে।", "প্রথম বাক্য এখানে শেষ হলো।"]);
  assert.equal(semi.length, 0);
  assert.equal(comma.length, 1);
  for (const c of [...sent, ...comma]) assert.equal(src.startsWith(c), true);
});

test("the complete text is never offered as an excerpt and short fragments are skipped", () => {
  assert.deepEqual(excerptTiers("ছোট।").flat(), []);
  assert.deepEqual(excerptTiers("একটি সম্পূর্ণ বাক্য যা এখানেই শেষ হয়েছে।").flat(), []);
});

test("isVerbatimExcerpt accepts exact prefixes (with suffix) and rejects edits", () => {
  const src = "প্রথম অংশ এখানে, দ্বিতীয় অংশ এখানে";
  assert.equal(isVerbatimExcerpt(src, "প্রথম অংশ এখানে," + EXCERPT_SUFFIX), true);
  assert.equal(isVerbatimExcerpt(src, "প্রথম অংশ ওখানে," + EXCERPT_SUFFIX), false);
  assert.equal(isVerbatimExcerpt(src, ""), false);
});
