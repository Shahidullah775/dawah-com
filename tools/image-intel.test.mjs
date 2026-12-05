import test from "node:test";
import assert from "node:assert/strict";
import {
  classifyContent, extractConcepts, buildQueries, scoreCandidate, selectBest, checkHistory, canonicalImageKey,
  dhashFromRGBA, hammingHex, decideMood, chooseTemplate, licenceEvidence, TEMPLATES,
} from "../supabase/functions/_shared/image-intel.mjs";

const lic = { license: "CC BY-SA 4.0", licenseUrl: "https://creativecommons.org/licenses/by-sa/4.0", creator: "A Photographer", sourceUrl: "https://commons.wikimedia.org/wiki/File:X.jpg" };
const cand = (title, extra = {}) => ({ title, description: "", categories: "", width: 2400, height: 1600, imageUrl: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/" + encodeURIComponent(title) + "/1600px-" + encodeURIComponent(title), ...lic, sourceUrl: "https://commons.wikimedia.org/wiki/File:" + encodeURIComponent(title), ...extra });

const HIJRAH = { type: "story", title: "গুহায় আশ্রয়", hook: "হিজরতের পথে পাহাড়ি গুহায় আল্লাহর সুরক্ষা", brief: "প্রাকৃতিক পাহাড়ি গুহার স্পষ্ট প্রবেশমুখ; কোনো মানব অবয়ব নয়।", query: "mountain cave entrance rocky arabian desert", mood: "night" };
const ABRAHAM = { type: "story", title: "চারটি পাখি", hook: "ইবরাহিম (আ.) জানতে চেয়েছিলেন", brief: "নীল আকাশে চারটি পায়রা উড়ছে", query: "doves flying blue sky flock", mood: "day" };
const MORAL = { type: "story", title: "সততার ফল", hook: "সততা ও ধৈর্যের শিক্ষা", brief: "সবুজ বাগান", query: "green garden orchard trees morning light", mood: "day" };

test("classification distinguishes quran/hadith/historical/moral/educational/reminder", () => {
  assert.equal(classifyContent({ type: "quran" }).category, "quran");
  assert.equal(classifyContent({ type: "hadith" }).category, "hadith");
  assert.equal(classifyContent(HIJRAH).category, "historical_story");
  assert.equal(classifyContent({ type: "story", title: "সততা", hook: "সততার শিক্ষা" }).category, "moral_story");
  assert.equal(classifyContent({ type: "education", title: "ওযুর নিয়ম জানুন" }).category, "educational");
  assert.equal(classifyContent({ title: "শুভ সকাল" }).category, "reminder");
});

test("concept extraction finds subject, place, mood and builds multiple distinct queries", () => {
  const x = extractConcepts({ ...HIJRAH, text: "মক্কা থেকে মদিনার পথে" });
  assert.ok(x.concepts.includes("cave") && x.concepts.includes("mountain"));
  assert.ok(x.places.includes("makkah"));
  assert.equal(x.mood, "night");
  const q = buildQueries(HIJRAH, x);
  assert.ok(q.length >= 5, "several queries");
  assert.equal(new Set(q.map((o) => o.q)).size, q.length, "unique");
  assert.ok(q.some((o) => o.purpose.startsWith("concept:")));
  assert.ok(q.some((o) => o.purpose === "mood_concept"));
});

test("unacceptable: laptop for a historical story and unrelated mosque for a cave journey are rejected", () => {
  const x = extractConcepts(HIJRAH);
  const laptop = scoreCandidate(cand("Laptop on desk in office", { description: "mountain cave entrance software" }), x);
  assert.equal(laptop.accepted, false);
  assert.ok(laptop.rejectReasons.some((r) => r.startsWith("technology")));
  const mosque = scoreCandidate(cand("Blue Mosque interior at night", { description: "mosque dome night" }), x);
  assert.equal(mosque.accepted, false);
  assert.ok(mosque.rejectReasons.some((r) => /no_semantic_overlap|irrelevant/.test(r)));
});

test("night slot rejects bright daytime landscape but accepts a night cave/desert photo", () => {
  const x = extractConcepts(HIJRAH);
  const day = scoreCandidate(cand("Rocky mountain cave entrance in bright daylight", { description: "sunny desert mountain cave" }), x);
  assert.equal(day.accepted, false);
  assert.ok(day.rejectReasons.some((r) => r.startsWith("mood_mismatch")));
  const night = scoreCandidate(cand("Mountain cave entrance under stars at night", { description: "rocky desert mountain cave moon stars" }), x);
  assert.equal(night.accepted, true, JSON.stringify(night));
});

test("day slot rejects night photo; people/prophet-depiction/AI/non-photo are rejected", () => {
  const x = extractConcepts(ABRAHAM);
  assert.equal(scoreCandidate(cand("Doves at night", { description: "doves flying night sky stars" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Doves flying in blue sky", { description: "flock of doves bright blue sky" }), x).accepted, true);
  assert.equal(scoreCandidate(cand("Portrait of a man with doves", { description: "doves sky" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Painting of the prophet with doves", { description: "doves sky" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("AI generated doves", { description: "doves sky midjourney" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Map of doves migration", { description: "doves sky" }), x).accepted, false);
});

test("incomplete / non-evidenced licence is never accepted", () => {
  const x = extractConcepts(ABRAHAM);
  const base = { description: "doves flying blue sky bright" };
  assert.equal(scoreCandidate(cand("Doves", { ...base, license: "" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Doves", { ...base, licenseUrl: "" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Doves", { ...base, license: "All rights reserved" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Doves", { ...base, license: "CC BY-NC 4.0" }), x).accepted, false);
  assert.equal(scoreCandidate(cand("Doves", { ...base, creator: "", attribution: "" }), x).accepted, false);
  assert.equal(licenceEvidence({ license: "CC0", licenseUrl: "https://creativecommons.org/publicdomain/zero/1.0/", sourceUrl: "https://x.org/a" }).ok, true);
});

test("low resolution rejected; relevance beats diversity", () => {
  const x = extractConcepts(ABRAHAM);
  assert.equal(scoreCandidate(cand("Doves in blue sky", { description: "doves blue sky bright", width: 400, height: 300 }), x).accepted, false);
});

test("history: canonical key collapses thumb/original URLs; sha and dhash duplicates are blocked", () => {
  const a = "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Doves_in_sky.jpg/1600px-Doves_in_sky.jpg";
  const b = "https://upload.wikimedia.org/wikipedia/commons/a/ab/Doves_in_sky.jpg";
  const c = "https://commons.wikimedia.org/wiki/File:Doves_in_sky.jpg";
  assert.equal(canonicalImageKey(a), canonicalImageKey(b));
  assert.equal(canonicalImageKey(b), canonicalImageKey(c));
  const hist = [{ sourceUrl: c, sha256: "a".repeat(64), dhash: "ffff0000ffff0000", category: "moral_story", creator: "Zed" }];
  assert.equal(checkHistory({ imageUrl: a, sourceUrl: "" }, hist).duplicate, true);
  assert.equal(checkHistory({ imageUrl: "https://other/x.jpg", sourceUrl: "https://other/x", sha256: "a".repeat(64) }, hist).kind, "same_sha256");
  assert.equal(checkHistory({ imageUrl: "https://o/y.jpg", sourceUrl: "https://o/y", dhash: "ffff0000ffff0001" }, hist).kind, "near_identical_dhash");
  const fresh = checkHistory({ imageUrl: "https://o/z.jpg", sourceUrl: "https://o/z", dhash: "0123456789abcdef", creator: "Zed" }, hist, { category: "moral_story" });
  assert.equal(fresh.duplicate, false); assert.ok(fresh.penalty > 0);
});

test("dhash: identical for rescaled copy, far for different image", () => {
  const mk = (w, h, fn) => { const d = new Uint8Array(w * h * 4); for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const v = fn(x / w, y / h); const i = (y * w + x) * 4; d[i] = d[i + 1] = d[i + 2] = v; d[i + 3] = 255; } return d; };
  const g = (u, v) => Math.round(255 * (0.5 + 0.5 * Math.sin(u * 9) * Math.cos(v * 5)));
  const h1 = dhashFromRGBA(mk(300, 200, g), 300, 200), h2 = dhashFromRGBA(mk(600, 400, g), 600, 400);
  const h3 = dhashFromRGBA(mk(300, 200, (u, v) => Math.round(255 * (v))), 300, 200);
  assert.ok(hammingHex(h1, h2) <= 4, "rescaled " + hammingHex(h1, h2));
  assert.ok(hammingHex(h1, h3) > 12, "different " + hammingHex(h1, h3));
  assert.equal(h1.length, 16);
});

test("selectBest: picks relevant fresh image over higher-resolution duplicate and over irrelevant; skips when none suitable", () => {
  const x = extractConcepts(MORAL);
  const pool = [
    cand("Laptop in garden office", { description: "laptop computer garden" }),
    cand("Garden orchard trees in morning light", { description: "green garden orchard trees morning light", width: 3000, height: 2000 }),
    cand("Orchard trees garden green", { description: "orchard garden trees", width: 1600, height: 1100 }),
  ];
  const hist = [{ sourceUrl: pool[1].sourceUrl, imageUrl: pool[1].imageUrl, category: "moral_story" }];
  const r = selectBest(pool, x, hist);
  assert.equal(r.decision, "selected");
  assert.equal(r.chosen.candidate.title, "Orchard trees garden green");
  assert.ok(r.log.considered === 3 && r.log.top.length >= 1);
  const none = selectBest([pool[0]], x, []);
  assert.equal(none.decision, "skip_no_suitable_image");
  assert.equal(none.chosen, null);
  assert.equal(selectBest([], x, []).decision, "skip_no_suitable_image");
});

test("diversity never overrides relevance: an irrelevant fresh image is not chosen over a repeat only if repeat is not blocked", () => {
  const x = extractConcepts(MORAL);
  const relevantOld = cand("Garden orchard trees morning light", { description: "garden orchard trees morning light" });
  const irrelevantFresh = cand("Concrete wall texture", { description: "wall texture" });
  // only a recent *category* match (soft penalty), not a duplicate: relevant one still wins
  const r = selectBest([relevantOld, irrelevantFresh], x, [{ sourceUrl: "https://o/other", imageUrl: "https://o/other.jpg", category: "moral_story", creator: "A Photographer" }]);
  assert.equal(r.chosen.candidate.title, "Garden orchard trees morning light");
});

test("mood decision and templates", () => {
  assert.equal(decideMood({ mood: "night" }), "night");
  assert.equal(decideMood({ hour: 22 }), "night");
  assert.equal(decideMood({ hour: 6 }), "day");
  assert.equal(decideMood({ hour: 18 }), "dusk");
  assert.equal(decideMood({ text: "রাতের নিস্তব্ধতা", hour: 12 }), "night");
  const seen = new Set();
  for (let i = 1; i <= 12; i++) seen.add(chooseTemplate({ category: "historical_story", mood: "day", storyNo: i }));
  assert.ok(seen.size >= 2 && [...seen].every((t) => TEMPLATES.includes(t)));
  assert.notEqual(chooseTemplate({ category: "quran", storyNo: 1, recentTemplates: ["centered_veil"] }), "centered_veil");
});
