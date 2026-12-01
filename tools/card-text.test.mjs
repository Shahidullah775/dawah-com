import test from "node:test";
import assert from "node:assert/strict";
import { prepareBengali } from "./card-text.mjs";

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
