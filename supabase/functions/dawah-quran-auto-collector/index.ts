import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const API = "https://quranenc.com/api/v1";
const TRANSLATION_KEY = "bengali_zakaria";
const PINNED_VERSION = "1.1.1";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-dawah-cron-token", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json; charset=utf-8" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return reply({ error: "server_configuration_missing" }, 503);

  const supabase = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const suppliedToken = req.headers.get("x-dawah-cron-token") ?? "";
  const { data: authorized, error: authError } = await supabase.rpc("dawah_hadith_cron_authorized", { p_token: suppliedToken });
  if (authError || authorized !== true) return reply({ error: "unauthorized" }, 401);

  const { data: claimRows, error: claimError } = await supabase.rpc("dawah_auto_import_claim");
  if (claimError) return reply({ error: "claim_failed", detail: claimError.message }, 500);
  if (!Array.isArray(claimRows) || claimRows.length === 0) {
    return reply({ success: true, status: "no_new_sura; awaiting_human_review" });
  }

  const sura = Number(claimRows[0].sura_number);
  const token = String(claimRows[0].claim_token);
  try {
    const sourceUrl = `${API}/translation/sura/${TRANSLATION_KEY}/${sura}`;
    const response = await fetch(sourceUrl);
    if (!response.ok) throw new Error(`quranenc_http_${response.status}`);
    const payload = await response.json();
    if (!Array.isArray(payload.result) || payload.result.length === 0) throw new Error("empty_or_invalid_sura_response");

    let previousGlobalId = 0;
    const rows = payload.result.map((row: Record<string, unknown>, index: number) => {
      const rowSura = Number(row.sura);
      const aya = Number(row.aya);
      const globalId = Number(row.id);
      if (rowSura !== sura || aya !== index + 1 || !Number.isInteger(globalId) || globalId <= previousGlobalId ||
          typeof row.arabic_text !== "string" || !row.arabic_text.trim() ||
          typeof row.translation !== "string" || !row.translation.trim()) {
        throw new Error(`source_integrity_check_failed_at_aya_${index + 1}`);
      }
      previousGlobalId = globalId;
      return {
        content_type: "quran",
        source_name: "QuranEnc — Dr. Abu Bakr Muhammad Zakaria",
        source_url: sourceUrl,
        source_version: PINNED_VERSION,
        translation_key: TRANSLATION_KEY,
        sura_number: sura,
        aya_number: aya,
        arabic_text: row.arabic_text,
        bengali_translation: row.translation,
        footnotes: typeof row.footnotes === "string" ? row.footnotes : null,
        reference_text: `সূরা ${sura}, আয়াত ${aya}`,
        arabic_source: "QuranEnc API Arabic field; exact-text comparison against Tanzil Uthmani v1.1 has not yet been verified; human source review required",
        raw_source: row,
      };
    });

    const { data, error } = await supabase.from("dawah_source_staging").upsert(rows, {
      onConflict: "source_name,source_version,sura_number,aya_number",
      ignoreDuplicates: true,
    }).select("id");
    if (error) throw error;

    const { error: finishError } = await supabase.rpc("dawah_auto_import_finish", {
      p_sura: sura, p_token: token, p_success: true, p_error: null,
    });
    if (finishError) throw finishError;

    return reply({
      success: true, status: "sura_staged_for_human_review", sura_number: sura,
      source_verses_received: rows.length, newly_staged: data?.length ?? 0,
      source: "QuranEnc", translation: "Dr. Abu Bakr Muhammad Zakaria",
      version: PINNED_VERSION, next_sura: sura < 114 ? sura + 1 : null,
    });
  } catch (error) {
    const detail = String(error).slice(0, 450);
    await supabase.rpc("dawah_auto_import_finish", {
      p_sura: sura, p_token: token, p_success: false, p_error: detail,
    });
    return reply({ success: false, status: "import_failed_will_retry", sura_number: sura, detail }, 502);
  }
});