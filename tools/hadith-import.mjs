export function validateHadithFile(payload, fileNumber) {
  const records = payload?.hadiths;
  if (!Array.isArray(records) || records.length === 0) throw new Error("unexpected_record_shape");
  const prefix = String(fileNumber);
  for (const record of records) {
    const value = String(record?.hadithnumber ?? "");
    if (!(value === prefix || (value.startsWith(prefix + ".") && /^\\d+$/.test(value.slice(prefix.length + 1))))) {
      throw new Error("hadith_number_mismatch");
    }
  }
  return records;
}
export function nonEmptyArabicRecords(records) {
  return records.filter((record) => typeof record?.text === "string" && record.text.trim().length > 0);
}
export function mapTranslationRecords(records) {
  return new Map(records.map((record) => [String(record?.hadithnumber ?? ""), record]));
}
export function assignSequenceNumbers(records, existingRows, currentMax) {
  const existing = new Map(existingRows.map((row) => [String(row.source_edition_number), Number(row.sequence_no)]));
  let next = Number(currentMax || 0) + 1;
  return records.map((record) => {
    const editionNumber = String(record?.arabicnumber ?? record?.hadithnumber);
    const saved = existing.get(editionNumber);
    const sequenceNo = Number.isInteger(saved) && saved > 0 ? saved : next++;
    existing.set(editionNumber, sequenceNo);
    return { record, edition_number: editionNumber, sequence_no: sequenceNo };
  });
}
