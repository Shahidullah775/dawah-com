import { createHash } from "node:crypto";

const SUPABASE_URL = process.env.SUPABASE_URL?.replace(/\/$/, "");
const SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
const SOURCE_URL = "https://raw.githubusercontent.com/iptvchecker/content-tanzil/main/tanzil-uthmani-1.1.txt";
const EXPECTED_SHA256 = "ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af";

if (!SUPABASE_URL || !SERVICE_ROLE_KEY) {
  throw new Error("Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the process environment; do not save them in a file.");
}

const download = await fetch(SOURCE_URL);
if (!download.ok) throw new Error("Tanzil download failed: HTTP " + download.status);
const rawText = await download.text();
const sha256 = createHash("sha256").update(rawText, "utf8").digest("hex");
if (sha256 !== EXPECTED_SHA256) throw new Error("Tanzil checksum mismatch: " + sha256);

const response = await fetch(SUPABASE_URL + "/rest/v1/rpc/dawah_tanzil_import", {
  method: "POST",
  headers: {
    apikey: SERVICE_ROLE_KEY,
    authorization: "Bearer " + SERVICE_ROLE_KEY,
    "content-type": "application/json",
  },
  body: JSON.stringify({ p_raw_text: rawText, p_sha256: sha256 }),
});
const resultText = await response.text();
if (!response.ok) throw new Error("Supabase import failed: HTTP " + response.status + " " + resultText.slice(0, 500));
console.log(resultText);
