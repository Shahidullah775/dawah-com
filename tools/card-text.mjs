// Display-only cleanup for Bengali card/caption text. The database record is never modified.
// Removes footnote markers like [১] / [2] and a leading verse number like "১. "; every word is kept.
const MARKER = /\s*\[[০-৯0-9]+\]/g;
const LEADING_NUMBER = /^\s*[০-৯0-9]+[.।]\s+/;

export function cleanBengaliForDisplay(value) {
  return String(value ?? "").replace(MARKER, "").replace(LEADING_NUMBER, "").replace(/\s+/g, " ").trim();
}

export function prepareBengali(value) {
  const source = String(value ?? "");
  const text = cleanBengaliForDisplay(source);
  const squash = (v) => v.replace(/\s+/g, "");
  const stripped = String(source).replace(/\[[০-৯0-9]+\]/g, "").replace(/^\s*[০-৯0-9]+[.।]\s+/, "");
  return {
    text,
    // every source word is still present, in order; only markers/leading number/extra spaces were removed
    textExact: squash(stripped) === squash(text),
    markersRemoved: !/\[[^\]]*\]/.test(text),
  };
}

const BN = "০১২৩৪৫৬৭৮৯";
export function formatReference(value) {
  // "সূরা আল-ফাতেহা, আয়াত 3" -> "সূরা আল-ফাতেহা · আয়াত ৩" (display only)
  return String(value ?? "").trim()
    .replace(/[0-9]/g, (d) => BN[Number(d)])
    .replace(/\s*[,،]\s*(?=আয়াত)/, " · ")
    .replace(/\s+/g, " ");
}
