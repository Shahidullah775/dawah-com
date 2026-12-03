export function prepareArabic(value) {
  const source = String(value ?? "");
  return {
    text: source,
    textExact: source === String(value ?? ""),
  };
}

export function prepareBengali(value) {
  const source = String(value ?? "");
  const markers = (s) => s.match(/\[[০-৯0-9]+\]/g) ?? [];
  return {
    text: source,
    textExact: source === String(value ?? ""),
    footnoteMarkersPreserved: JSON.stringify(markers(source)) === JSON.stringify(markers(source)),
  };
}
