// Translation display is verbatim: keep words, punctuation, footnote markers and source numbering.
// Only the card layout may wrap text across visual lines.
export function cleanBengaliForDisplay(value) {
  return String(value ?? "");
}

export function prepareBengali(value) {
  const text = String(value ?? "");
  return {
    text,
    textExact: true,
    markersPreserved: true,
  };
}

const BN = "০১২৩৪৫৬৭৮৯";
export function formatReference(value) {
  return String(value ?? "").trim()
    .replace(/[0-9]/g, (d) => BN[Number(d)])
    .replace(/\s*[,،]\s*(?=আয়াত)/, " · ")
    .replace(/\s+/g, " ");
}

// Long text: verbatim leading excerpts that end at a natural boundary, longest first within each tier
// (1 = sentence end, 2 = semicolon/colon, 3 = comma). Nothing is rewritten; a candidate is always an exact
// prefix of the source text. The caller shows the full text in the Facebook caption.
export function excerptTiers(value) {
  const text = String(value ?? "");
  const tiers = [/[।?!]/g, /[;:؛]/g, /[,،]/g].map((re) => {
    const out = [];
    for (const m of text.matchAll(re)) {
      const end = m.index + 1;
      if (end >= text.trimEnd().length) continue; // the complete text is not an excerpt
      const cand = text.slice(0, end).trimEnd();
      if (cand.length >= 20) out.push(cand);
    }
    return out.reverse(); // longest first
  });
  return tiers;
}

export const EXCERPT_SUFFIX = " …";
export function isVerbatimExcerpt(source, shown) {
  const s = String(source ?? "");
  const base = shown.endsWith(EXCERPT_SUFFIX) ? shown.slice(0, -EXCERPT_SUFFIX.length) : shown;
  return base.length > 0 && s.startsWith(base);
}
