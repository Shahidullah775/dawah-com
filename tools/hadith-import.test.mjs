import test from "node:test";
import assert from "node:assert/strict";
import { validateHadithFile, nonEmptyArabicRecords, mapTranslationRecords, assignSequenceNumbers } from "../supabase/functions/dawah-hadith-arabic-collector/hadith-import.mjs";

test("accepts multiple editions in one source file", () => {
  const rows = validateHadithFile({ hadiths: [{ hadithnumber: 402 }, { hadithnumber: 402.2 }] }, 402);
  assert.equal(rows.length, 2);
});
test("rejects a record whose hadith number belongs to another file", () => {
  assert.throws(() => validateHadithFile({ hadiths: [{ hadithnumber: 403 }] }, 402), /hadith_number_mismatch/);
});
test("skips empty Arabic variants without losing non-empty records", () => {
  const rows = nonEmptyArabicRecords([{ text: "" }, { text: "  " }, { text: "Arabic text" }]);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].text, "Arabic text");
});
test("matches Bengali translations by exact upstream hadith number", () => {
  const map = mapTranslationRecords([{ hadithnumber: 402, text: "first" }, { hadithnumber: 402.2, text: "second" }]);
  assert.equal(map.get("402.2").text, "second");
});
test("assigns distinct sequential queue numbers for variants in one source file", () => {
  const assigned = assignSequenceNumbers([{ hadithnumber: 402, arabicnumber: 402 }, { hadithnumber: 402.2, arabicnumber: 402.2 }], [], 401);
  assert.deepEqual(assigned.map((x) => x.sequence_no), [402, 403]);
});
test("preserves assigned sequence numbers on retries", () => {
  const assigned = assignSequenceNumbers([{ hadithnumber: 402, arabicnumber: 402 }, { hadithnumber: 402.2, arabicnumber: 402.2 }], [{ source_edition_number: "402", sequence_no: 402 }, { source_edition_number: "402.2", sequence_no: 403 }], 403);
  assert.deepEqual(assigned.map((x) => x.sequence_no), [402, 403]);
});
test("separates upstream file numbers from publication order for Sahih Muslim", () => {
  const assigned = assignSequenceNumbers([{ hadithnumber: 93, arabicnumber: "8.01" }], [], 0);
  assert.equal(assigned[0].sequence_no, 1);
  assert.equal(assigned[0].edition_number, "8.01");
});
