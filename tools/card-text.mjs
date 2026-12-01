export function prepareArabic(value) {
  const source = String(value ?? "");
  const text = source.replace(/\s+/g, " ").trim();
  return {
    text,
    textExact: source.replace(/\s+/g, " ").trim() === text,
  };
}

export function prepareBengali(value) {
  const source = String(value ?? "");
  const text = source.replace(/\s+/g, " ").trim();
  const markers = (s) => s.match(/\[[০-৯0-9]+\]/g) ?? [];
  return {
    text,
    textExact: source.replace(/\s+/g, " ").trim() === text,
    footnoteMarkersPreserved: JSON.stringify(markers(source)) === JSON.stringify(markers(text)),
  };
}
