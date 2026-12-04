import test from "node:test";
import assert from "node:assert/strict";
import { prepareBengali, cleanBengaliForDisplay, formatReference } from "./card-text.mjs";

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
