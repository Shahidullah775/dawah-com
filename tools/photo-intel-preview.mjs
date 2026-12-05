// End-to-end preview/test of the photo intelligence path using the real modules and real Chromium rendering:
//   content -> classify/concepts/queries -> candidate pool -> selectBest (licence/relevance/mood/history)
//   -> template choice -> renderStoryCard -> PNG + metadata assertions.
// Candidate *metadata* mimics Wikimedia/Openverse API shapes; the pixel backgrounds are SYNTHETIC procedural
// stand-ins (clearly named synthetic-*) because CI has no licensed photos and we never fabricate sources.
// Nothing here talks to Supabase, Facebook or any paid service.
import { chromium } from "playwright";
import { mkdirSync, writeFileSync } from "node:fs";
import { HTML, SIZE, renderStoryCard } from "./story-card-core.mjs";
import {
  classifyContent, extractConcepts, buildQueries, selectBest, chooseTemplate, decideMood, TEMPLATES,
} from "../supabase/functions/_shared/image-intel.mjs";

const OUT = "preview-output/intel";
mkdirSync(OUT, { recursive: true });

// ---- synthetic backgrounds (SVG) -------------------------------------------------------------
const svg = (body) => "data:image/svg+xml;base64," + Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="2000" viewBox="0 0 1600 2000">${body}</svg>`).toString("base64");
const stars = Array.from({ length: 90 }, (_, i) => `<circle cx="${(i * 197) % 1600}" cy="${(i * 131) % 1100}" r="${1 + (i % 3)}" fill="#fff" opacity="${0.5 + (i % 5) / 10}"/>`).join("");
const BG = {
  cave_night: svg(`<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#050b1c"/><stop offset="1" stop-color="#1a2440"/></linearGradient></defs><rect width="1600" height="2000" fill="url(#s)"/>${stars}<circle cx="1180" cy="330" r="90" fill="#e9edf5"/><polygon points="0,1500 380,900 760,1350 1100,820 1600,1400 1600,2000 0,2000" fill="#10131c"/><ellipse cx="800" cy="1430" rx="230" ry="150" fill="#02030a"/>`),
  cave_day: svg(`<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#6fb4ee"/><stop offset="1" stop-color="#f1e2bd"/></linearGradient></defs><rect width="1600" height="2000" fill="url(#s)"/><circle cx="1200" cy="320" r="110" fill="#fff6c9"/><polygon points="0,1500 380,900 760,1350 1100,820 1600,1400 1600,2000 0,2000" fill="#a98b64"/><ellipse cx="800" cy="1430" rx="230" ry="150" fill="#2b2118"/>`),
  desert_dusk: svg(`<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3b2a52"/><stop offset="0.6" stop-color="#e58a4b"/><stop offset="1" stop-color="#7a4a2b"/></linearGradient></defs><rect width="1600" height="2000" fill="url(#s)"/><path d="M0 1500 Q400 1300 800 1480 T1600 1420 V2000 H0Z" fill="#59341f"/>`),
  doves_sky: svg(`<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3d8fe0"/><stop offset="1" stop-color="#cfe8ff"/></linearGradient></defs><rect width="1600" height="2000" fill="url(#s)"/>${[[400, 700], [800, 520], [1150, 820], [650, 1000]].map(([x, y]) => `<path d="M${x} ${y} q40 -60 80 0 q40 -60 80 0 q-80 40 -160 0z" fill="#fff"/>`).join("")}<ellipse cx="300" cy="400" rx="260" ry="70" fill="#fff" opacity=".8"/>`),
  garden_day: svg(`<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#bfe3ff"/><stop offset="1" stop-color="#e8f4d0"/></linearGradient></defs><rect width="1600" height="2000" fill="url(#s)"/><rect y="1300" width="1600" height="700" fill="#4c8a3d"/>${[300, 700, 1100, 1450].map((x, i) => `<rect x="${x - 20}" y="${1000 + i * 30}" width="40" height="360" fill="#5a3b22"/><circle cx="${x}" cy="${900 + i * 30}" r="190" fill="#2f7a34"/>`).join("")}`),
  office_laptop: svg(`<rect width="1600" height="2000" fill="#dfe3e8"/><rect x="300" y="900" width="1000" height="620" rx="30" fill="#2b2f36"/><rect x="340" y="940" width="920" height="540" fill="#8ec5ff"/><rect x="200" y="1540" width="1200" height="60" rx="20" fill="#9aa1ab"/>`),
};

// ---- scenarios -------------------------------------------------------------------------------
const lic = { license: "CC BY-SA 4.0", licenseUrl: "https://creativecommons.org/licenses/by-sa/4.0/", creator: "Example Photographer" };
const cand = (title, description, bg, extra = {}) => ({
  provider: "wikimedia_commons", title, description, categories: "", width: 2400, height: 3000, bg, ...lic,
  sourceUrl: "https://commons.wikimedia.org/wiki/File:" + encodeURIComponent(title.replace(/ /g, "_")) + ".jpg",
  imageUrl: "https://upload.wikimedia.org/wikipedia/commons/a/ab/" + encodeURIComponent(title.replace(/ /g, "_")) + ".jpg",
  attribution: "Example Photographer · CC BY-SA 4.0", ...extra,
});

const S = [
  { id: "historical-night", expectBg: "cave_night",
    content: { type: "story", title: "গুহায় আশ্রয়", hook: "পাহাড়ি গুহায় আশ্রয়ের পথে আল্লাহর সুরক্ষা", brief: "প্রাকৃতিক পাহাড়ি গুহার স্পষ্ট প্রবেশমুখ; কোনো মানব অবয়ব নয়।", query: "mountain cave entrance rocky arabian desert", mood: "night", text: "হিজরতের পথে মক্কা থেকে মদিনা", storyNo: 8 },
    pool: [cand("Laptop on office desk", "laptop computer mountain cave software", "office_laptop"), cand("Mountain cave entrance bright daylight", "sunny rocky desert mountain cave entrance", "cave_day"), cand("Mountain cave entrance at night under stars", "rocky arabian desert mountain cave moon stars", "cave_night")] },
  { id: "moral-day", expectBg: "garden_day",
    content: { type: "story", title: "সততার ফল", hook: "সততা ও ধৈর্য সবসময় সুফল বয়ে আনে", brief: "সবুজ বাগান", query: "green garden orchard trees morning light", mood: "day", storyNo: 9 },
    pool: [cand("Orchard trees garden repeated", "green garden orchard trees morning light", "garden_day"), cand("Green garden orchard fresh view", "green garden orchard trees morning light bright", "garden_day", { creator: "Another Photographer" }), cand("Computer keyboard garden", "keyboard computer green", "office_laptop")],
    history: [{ sourceUrl: "https://commons.wikimedia.org/wiki/File:Orchard_trees_garden_repeated.jpg", imageUrl: "", category: "moral_story" }], expectTitle: "Green garden orchard fresh view" },
  { id: "historical-day-birds", expectBg: "doves_sky",
    content: { type: "story", title: "চারটি পাখি", hook: "মৃতকে জীবিত করার নিদর্শন দেখার আকাঙ্ক্ষা", brief: "নীল আকাশে চারটি পায়রা উড়ছে", query: "doves flying blue sky flock", mood: "day", text: "প্রাচীন ঘটনা", storyNo: 3 },
    pool: [cand("Doves flying in blue sky", "flock of doves flying bright blue sky", "doves_sky")] },
  { id: "dusk", expectBg: "desert_dusk",
    content: { type: "story", title: "সফর", hook: "দীর্ঘ সফরের পথে ধৈর্যের শিক্ষা", brief: "মরুভূমির পথে সূর্যাস্ত", query: "desert road sunset dunes caravan route", mood: "dusk", storyNo: 12 },
    pool: [cand("Desert road at sunset dunes", "arabian desert dunes road sunset golden hour", "desert_dusk")] },
  { id: "no-suitable-image", expectSkip: true,
    content: { type: "story", title: "গুহা", hook: "পাহাড়ি গুহা", brief: "গুহা", query: "mountain cave entrance rocky", mood: "night", storyNo: 5 },
    pool: [cand("Laptop on desk", "laptop computer office", "office_laptop"), cand("Cave photo no licence", "mountain cave entrance rocky night stars", "cave_night", { license: "", licenseUrl: "" })] },
  { id: "failed-search", expectSkip: true, content: { type: "story", title: "গুহা", hook: "পাহাড়ি গুহা", query: "mountain cave", mood: "day", storyNo: 6 }, pool: [] },
  { id: "all-repeated", expectSkip: true,
    content: { type: "story", title: "পাখি", hook: "পায়রা", query: "doves flying blue sky", mood: "day", storyNo: 7 },
    pool: [cand("Doves flying in blue sky", "flock of doves flying bright blue sky", "doves_sky")],
    history: [{ sourceUrl: "https://commons.wikimedia.org/wiki/File:Doves_flying_in_blue_sky.jpg", imageUrl: "", category: "moral_story" }] },
];

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: SIZE });
await page.setContent(HTML, { waitUntil: "networkidle" });
const shot = async (name) => { const buf = await page.locator("#card").screenshot({ type: "png" }); writeFileSync(`${OUT}/${name}.png`, buf); return buf.length; };
const fails = [];
const report = [];

for (const sc of S) {
  const cls = classifyContent(sc.content);
  const extracted = extractConcepts({ ...sc.content, mood: decideMood({ mood: sc.content.mood }) });
  const queries = buildQueries(sc.content, extracted);
  const sel = selectBest(sc.pool, extracted, sc.history ?? [], { category: extracted.category });
  const row = { id: sc.id, category: cls.category, mood: extracted.mood, concepts: extracted.concepts, queries: queries.length, decision: sel.decision, chosen: sel.chosen?.candidate.title ?? null, score: sel.chosen?.score ?? null, rejected: sel.evaluated.filter((e) => !e.accepted).map((e) => ({ t: e.candidate.title, r: e.rejectReasons.slice(0, 2) })) };
  if (sc.expectSkip) {
    if (sel.decision !== "skip_no_suitable_image") fails.push(`${sc.id}: expected skip, got ${sel.decision} (${row.chosen})`);
    row.rendered = false;
  } else {
    if (sel.decision !== "selected") fails.push(`${sc.id}: expected selection, got ${sel.decision}`);
    else {
      if (sel.chosen.candidate.bg !== sc.expectBg) fails.push(`${sc.id}: chose bg ${sel.chosen.candidate.bg}, expected ${sc.expectBg}`);
      if (sc.expectTitle && sel.chosen.candidate.title !== sc.expectTitle) fails.push(`${sc.id}: chose '${sel.chosen.candidate.title}'`);
      const c = sel.chosen.candidate;
      if (!c.sourceUrl || !c.license || !c.licenseUrl || !c.attribution) fails.push(`${sc.id}: licence/source metadata lost`);
      const template = chooseTemplate({ category: cls.category, mood: extracted.mood, storyNo: sc.content.storyNo });
      const item = { title_bn: sc.content.title, card_hook_bn: sc.content.hook, image_mood: extracted.mood };
      const after = await renderStoryCard(page, item, BG[c.bg], { template, mood: extracted.mood });
      if (!after.ok || !after.noTruncation || !after.fontOk) fails.push(`${sc.id}: render failed ${JSON.stringify(after)}`);
      else if (!after.drawn.includes(sc.content.hook.split(/\s+/)[0])) { /* hook is wrapped; verify verbatim below */ }
      if (after.ok && after.drawn.filter((t) => sc.content.hook.includes(t)).join(" ").replace(/\s+/g, " ") !== sc.content.hook.replace(/\s+/g, " ")) fails.push(`${sc.id}: hook text not drawn verbatim`);
      row.template = template; row.pngBytes = await shot(`after-${sc.id}-${template}`); row.rendered = true;
      row.licence = { license: c.license, licenseUrl: c.licenseUrl, creator: c.creator, sourceUrl: c.sourceUrl };
      // BEFORE: legacy behaviour = first candidate with an allowed licence wins, legacy template, no mood/relevance check
      const legacy = sc.pool.find((p) => p.license && p.licenseUrl);
      if (legacy) { const b = await renderStoryCard(page, item, BG[legacy.bg], { template: "editorial_bottom", mood: sc.content.mood }); if (b.ok) { await shot(`before-${sc.id}-legacy`); row.legacyPick = legacy.title; } }
    }
  }
  report.push(row);
}

// template variety on identical content: all four templates must render without clipping/overlap
const base = { title_bn: "ঈমানের দৃঢ়তা", card_hook_bn: "এক কিশোরের ঈমানের দৃঢ়তা রাজার জুলুমের সামনে সত্যকে প্রকাশ করল।", image_mood: "night" };
for (const t of TEMPLATES) {
  const r = await renderStoryCard(page, base, BG.cave_night, { template: t, mood: "night" });
  if (!r.ok) fails.push(`template ${t}: ${r.reason}`); else await shot(`template-${t}-night`);
}
for (const t of ["editorial_bottom", "centered_veil"]) { const r = await renderStoryCard(page, { ...base, image_mood: "day" }, BG.garden_day, { template: t, mood: "day" }); if (!r.ok) fails.push(`template ${t} day: ${r.reason}`); else await shot(`template-${t}-day`); }
// Bengali edge cases: conjuncts + punctuation + marker-like brackets must render; hopelessly long hook must fail loudly
const edge = await renderStoryCard(page, { title_bn: "ক্ষ্ম ন্ত্র স্ত্রী — ‘উদ্ধৃতি’ (১)", card_hook_bn: "বিশ্বাস, ধৈর্য ও কৃতজ্ঞতা: ক্ষুদ্র কাজেও বরকত!", image_mood: "day" }, BG.garden_day, { template: "editorial_bottom", mood: "day" });
if (!edge.ok) fails.push("bengali conjunct edge: " + edge.reason); else await shot("edge-bengali-conjuncts");
const tooLong = await renderStoryCard(page, { title_bn: "দীর্ঘ", card_hook_bn: "শব্দ ".repeat(120).trim(), image_mood: "day" }, BG.garden_day, { template: "editorial_bottom", mood: "day" });
if (tooLong.ok || tooLong.reason !== "story_hook_does_not_fit") fails.push("overlong hook must be refused, got " + JSON.stringify(tooLong).slice(0, 120));
await browser.close();

writeFileSync(`${OUT}/report.json`, JSON.stringify(report, null, 2));
console.log(JSON.stringify(report.map(({ rejected, ...r }) => r), null, 1));
if (fails.length) { console.error("PHOTO-INTEL PREVIEW FAILURES:\n- " + fails.join("\n- ")); process.exit(1); }
console.log("photo-intel preview: all scenarios passed");
