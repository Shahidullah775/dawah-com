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
