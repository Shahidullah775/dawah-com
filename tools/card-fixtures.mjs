// Neutral synthetic Bengali fixtures (NOT scripture) for layout QA. They mimic real structure:
// sentence ends (।), clauses (, ;), footnote markers [১], and a very long no-boundary run.
const S = [
  "সত্য কথা বলা মানুষের চরিত্রের সবচেয়ে বড় সৌন্দর্য [১]।",
  "যে ব্যক্তি অন্যের উপকার করে, সে নিজের জন্যই কল্যাণ সঞ্চয় করে; আর যে অবহেলা করে, সে নিজেরই ক্ষতি ডেকে আনে।",
  "ধৈর্য ধরো এবং ভালো কাজে অগ্রসর হও, কারণ সময়ের সঙ্গে সঙ্গে প্রতিটি কঠিন পথ সহজ হয়ে যায় [২]।",
  "প্রতিবেশীর হক আদায় করা, দরিদ্রকে সাহায্য করা এবং ইয়াতিমের প্রতি দয়া দেখানো একজন মানুষের প্রকৃত পরিচয়।",
  "অহংকার মানুষকে সত্য থেকে দূরে সরিয়ে দেয়, আর বিনয় তাকে সবার হৃদয়ের কাছে পৌঁছে দেয়।",
  "জ্ঞান অর্জনের পথে যে কষ্ট স্বীকার করে, তার জন্য আল্লাহ জান্নাতের পথ সহজ করে দেন।",
];
const noBoundary = (n) => Array.from({ length: n }, (_, i) => S[i % S.length].replace(/[।;,\[\]১২]/g, "")).join(" ");

export const FIXTURES = [
  { name: "short", text: S[0], expect: { mode: "full" } },
  { name: "medium-full", text: S[1] + " " + S[2], expect: { mode: "full" } },
  { name: "long-sentences", text: S.join(" ").repeat(2), expect: { mode: "excerpt", tier: 1 } },
  { name: "long-clauses-only", text: S.join(" ").replace(/[।;]/g, ",").repeat(2).replace(/,\s*$/, ""), expect: { mode: "excerpt", tier: 3 } },
  { name: "edge-no-boundary-fallback", text: noBoundary(8).slice(0, 640), expect: { mode: "full_small" } },
  { name: "edge-impossible", text: noBoundary(60), expect: { ok: false, reason: "bengali_does_not_fit" } },
];
export const REF = "সূরা নমুনা · আয়াত ১";
export const CREDIT = "প্রাথমিক বাংলা অনুবাদ — নমুনা উৎস";
