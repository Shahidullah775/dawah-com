import test from "node:test";
import assert from "node:assert/strict";
import { prepareBengali, cleanBengaliForDisplay, formatReference } from "./card-text.mjs";

test("removes footnote markers but keeps every word", () => {
  const r = prepareBengali("আমরা শুধু আপনারই ‘ইবাদাত [১] করি [২], এবং");
  assert.equal(r.text, "আমরা শুধু আপনারই ‘ইবাদাত করি, এবং");
  assert.equal(r.textExact, true);
  assert.equal(r.markersRemoved, true);
});

test("removes ASCII-digit markers and a leading verse number", () => {
  assert.equal(cleanBengaliForDisplay("১. আলিফ- লাম- মিম [1],"), "আলিফ- লাম- মিম,");
});

test("collapses whitespace and line breaks", () => {
  assert.equal(cleanBengaliForDisplay("একটি  বাক্য\nদ্বিতীয় বাক্য [৩]!"), "একটি বাক্য দ্বিতীয় বাক্য!");
});

test("flags text that still contains brackets", () => {
  assert.equal(prepareBengali("টেক্সট [টীকা] এখানে").markersRemoved, false);
});

test("never adds or drops words", () => {
  const r = prepareBengali("বিচার দিনের মালিক [১]।");
  assert.equal(r.text, "বিচার দিনের মালিক।");
  assert.equal(r.textExact, true);
});

test("formats the reference with Bengali digits and a dot separator", () => {
  assert.equal(formatReference("সূরা আল-ফাতেহা, আয়াত 3"), "সূরা আল-ফাতেহা · আয়াত ৩");
  assert.equal(formatReference("সূরা আল-বাকারা, আয়াত ২৫৫"), "সূরা আল-বাকারা · আয়াত ২৫৫");
});
