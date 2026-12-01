import test from "node:test";
import assert from "node:assert/strict";
import { prepareArabic, prepareBengali } from "./card-text.mjs";

test("preserves Arabic letters and diacritics", () => {
  const source = "بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ";
  const result = prepareArabic(source);
  assert.equal(result.text, source);
  assert.equal(result.textExact, true);
});

test("does not remove Quran Arabic punctuation or verse text", () => {
  const source = "وَالضُّحَىٰ ۝١";
  const result = prepareArabic(source);
  assert.equal(result.text, source);
  assert.equal(result.textExact, true);
});

test("keeps Bengali footnote markers exactly", () => {
  const result = prepareBengali("দয়াময়, পরম দয়ালু [১] এবং [2]");
  assert.equal(result.text, "দয়াময়, পরম দয়ালু [১] এবং [2]");
  assert.equal(result.footnoteMarkersPreserved, true);
  assert.equal(result.textExact, true);
});

test("does not strip a leading verse number", () => {
  const result = prepareBengali("১. আল্লাহর নামে, যিনি পরম করুণাময় [১]");
  assert.equal(result.text, "১. আল্লাহর নামে, যিনি পরম করুণাময় [১]");
  assert.equal(result.footnoteMarkersPreserved, true);
});

test("normalizes whitespace only; it does not rewrite words or punctuation", () => {
  const result = prepareBengali("একটি  বাক্য\nদ্বিতীয় বাক্য — [৩]!");
  assert.equal(result.text, "একটি বাক্য দ্বিতীয় বাক্য — [৩]!");
  assert.equal(result.textExact, true);
  assert.equal(result.footnoteMarkersPreserved, true);
});
