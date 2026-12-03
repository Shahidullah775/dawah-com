import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const REPO = "https://raw.githubusercontent.com/fawazahmed0/hadith-api/df57907be35291c91ad6a6691180e22ca9920784";
const BLOB = "https://github.com/fawazahmed0/hadith-api/blob/df57907be35291c91ad6a6691180e22ca9920784";
const COMMIT = "df57907be35291c91ad6a6691180e22ca9920784";
const EDITIONS = {
  bukhari: { arabic: "ara-bukhari", bengali: "ben-bukhari" },
  muslim: { arabic: "ara-muslim", bengali: "ben-muslim" },
  tirmidhi: { arabic: "ara-tirmidhi", bengali: "ben-tirmidhi" },
} as const;
const LICENSE_NOTE = "Unlicense (repository LICENSE); dataset-level provenance/redistribution rights not independently verified — human review required";
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json; charset=utf-8" } });

import { validateHadithFile, nonEmptyArabicRecords, mapTranslationRecords, assignSequenceNumbers } from "./hadith-import.mjs";

async function fetchHadithFile(edition: string, number: number) {
  const path = `editions/${edition}/${number}.json`;
  const url = `${REPO}/${path}`;
  const response = await fetch(url, { headers: { Accept: "application/json" } });
  if (!response.ok) throw new Error(`${edition}_http_${response.status}`);
  const payload = await response.json();
  const hadiths = validateHadithFile(payload, number);
  return { hadiths, url, metadataName: typeof payload?.metadata?.name === "string" ? payload.metadata.name : edition };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return json({ error: "server_configuration_missing" }, 503);

  const supabase = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const suppliedToken = req.headers.get("x-dawah-cron-token") ?? "";
  const { data: authorized, error: authError } = await supabase.rpc("dawah_hadith_cron_authorized", { p_token: suppliedToken });
  if (authError || authorized !== true) return json({ error: "unauthorized" }, 401);

  const results: Array<Record<string, unknown>> = [];
  for (const collection of ["bukhari", "muslim", "tirmidhi"] as const) {
    const { arabic: arabicEdition, bengali: bengaliEdition } = EDITIONS[collection];
    const { data: claims, error: claimError } = await supabase.rpc("dawah_hadith_auto_import_claim", { p_collection: collection });
    if (claimError) {
      results.push({ collection, status: "claim_failed", detail: claimError.message });
      continue;
    }
    if (!Array.isArray(claims) || claims.length === 0) {
      results.push({ collection, status: "not_due_or_complete" });
      continue;
    }

    const number = Number(claims[0].source_number);
    const token = String(claims[0].claim_token);
    const arabicPath = `editions/${arabicEdition}/${number}.json`;
    const sourceUrl = `${REPO}/${arabicPath}`;
    const blobUrl = `${BLOB}/${arabicPath}`;

    try {
      const arabic = await fetchHadithFile(arabicEdition, number);
      const nonEmptyArabic = nonEmptyArabicRecords(arabic.hadiths);
      if (nonEmptyArabic.length === 0) {
        const { data: finished, error: finishError } = await supabase.rpc("dawah_hadith_auto_import_finish", {
          p_collection: collection, p_number: number, p_token: token, p_outcome: "skipped_empty_text",
          p_source_url: sourceUrl, p_detail: "All records in this source file have empty Arabic text; skipped without staging.",
        });
        if (finishError || finished !== true) throw new Error(finishError?.message ?? "cursor_finish_failed");
        results.push({ collection, number, status: "skipped_empty_arabic", records_in_file: arabic.hadiths.length });
        continue;
      }

      let bengaliByNumber = new Map<string, Record<string, unknown>>();
      let bengaliUrl: string | null = null;
      let translationStatus = "not_found_or_unverified";
      try {
        const bengali = await fetchHadithFile(bengaliEdition, number);
        bengaliUrl = bengali.url;
        bengaliByNumber = mapTranslationRecords(bengali.hadiths);
        translationStatus = "staged_pending_translator_and_scholar_review";
      } catch (_translationError) {
        // Preserve Arabic source records; never fabricate or infer a Bengali translation.
      }

      const apiVersion = `git-${COMMIT}`;
      const { data: existingRows, error: existingError } = await supabase
        .from("dawah_hadith_source_staging")
        .select("source_edition_number,sequence_no")
        .eq("collection", collection)
        .eq("source_number", number)
        .eq("api_version", apiVersion);
      if (existingError) throw existingError;

      const { data: maxRows, error: maxError } = await supabase
        .from("dawah_hadith_source_staging")
        .select("sequence_no")
        .eq("collection", collection)
        .order("sequence_no", { ascending: false })
        .limit(1);
      if (maxError) throw maxError;
      const currentMax = Number(maxRows?.[0]?.sequence_no ?? 0);
      const assigned: Array<{ record: Record<string, unknown>; edition_number: string; sequence_no: number }> = assignSequenceNumbers(nonEmptyArabic, existingRows ?? [], currentMax);

      const rows = assigned.map(({ record, edition_number, sequence_no }) => {
        const hadithNumber = String(record.hadithnumber);
        const bengaliRecord = bengaliByNumber.get(hadithNumber);
        const candidate = typeof bengaliRecord?.text === "string" ? bengaliRecord.text.trim() : "";
        const bengaliText = candidate || null;
        return {
          collection,
          source_name: "fawazahmed0/hadith-api — Arabic edition",
          source_url: sourceUrl,
          api_version: apiVersion,
          data_version: COMMIT,
          source_number: number,
          sequence_no,
          source_edition_number: edition_number,
          reference_text: `${arabic.metadataName} — edition number ${edition_number} (source file ${number})`,
          arabic_text: String(record.text),
          canonical_url: blobUrl,
          arabic_license: LICENSE_NOTE,
          source_status: "pending independent dataset-rights and scholar review",
          bengali_translation: bengaliText,
          translation_source: bengaliText
            ? `fawazahmed0/hadith-api ${bengaliEdition}; translator attribution unavailable; source: ${bengaliUrl}; human verification required`
            : null,
          review_status: "pending_review",
        };
      });

      const { error: upsertError } = await supabase.from("dawah_hadith_source_staging")
        .upsert(rows, {
          onConflict: "collection,source_number,source_edition_number,api_version",
          ignoreDuplicates: false,
        });
      if (upsertError) throw upsertError;

      const withTranslation = rows.filter((row) => !!row.bengali_translation).length;
      const detail = `Staged ${rows.length} Arabic record(s) from source file ${number}; ${withTranslation} have Bengali text pending translator attribution and scholar review.`;
      const { data: finished, error: finishError } = await supabase.rpc("dawah_hadith_auto_import_finish", {
        p_collection: collection, p_number: number, p_token: token, p_outcome: "staged",
        p_source_url: sourceUrl, p_detail: detail,
      });
      if (finishError || finished !== true) throw new Error(finishError?.message ?? "cursor_finish_failed");

      results.push({
        collection, number, records_staged: rows.length,
        sequence_numbers: rows.map((row) => row.sequence_no),
        status: withTranslation ? "records_staged_for_review" : "arabic_only_staged_for_review",
        bengali_translation: translationStatus,
      });
    } catch (error) {
      const detail = String(error).slice(0, 450);
      await supabase.rpc("dawah_hadith_auto_import_finish", {
        p_collection: collection, p_number: number, p_token: token, p_outcome: "failed",
        p_source_url: sourceUrl, p_detail: detail,
      });
      results.push({ collection, number, status: "failed_will_retry", detail });
    }
  }

  return json({
    success: results.every((item) => item.status !== "failed_will_retry" && item.status !== "claim_failed"),
    status: "arabic_bengali_staging",
    pinned_source_commit: COMMIT,
    results,
    note: "Translations are staged only. Translator attribution, dataset rights, and scholarly verification remain required; no record is approved, published, or sent to Facebook.",
  });
});