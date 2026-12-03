import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-dawah-worker-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), {
  status, headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
});
function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
const TRANSLATION_KEY = "bengali_zakaria";
const EXPECTED_VERSION = "1.1.1";
const API = "https://quranenc.com/api/v1";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const expected = Deno.env.get("DAWAH_WORKER_SECRET") ?? "";
  const supplied = req.headers.get("x-dawah-worker-secret") ?? "";
  if (expected.length < 32 || !constantTimeEqual(supplied, expected)) {
    return json({ error: "unauthorized" }, 401);
  }
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return json({ error: "server_configuration_missing" }, 503);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }
  const sura = Number(body.sura_number);
  const op = String(body.op ?? "preview");
  if (!Number.isInteger(sura) || sura < 1 || sura > 114) {
    return json({ error: "sura_number_must_be_1_to_114" }, 400);
  }
  if (op !== "preview" && op !== "import_sura") {
    return json({ error: "unsupported_operation" }, 400);
  }

  try {
    const listResponse = await fetch(`${API}/translations/list/bn?localization=bn`);
    if (!listResponse.ok) return json({ error: "translation_catalog_unavailable", upstream_status: listResponse.status }, 502);
    const catalog = await listResponse.json();
    const edition = (catalog.translations ?? []).find((item: Record<string, unknown>) => item.key === TRANSLATION_KEY);
    if (!edition) return json({ error: "approved_translation_key_not_found" }, 502);
    const version = String(edition.version ?? "");
    if (version !== EXPECTED_VERSION) {
      return json({ error: "translation_version_changed_review_required", expected: EXPECTED_VERSION, actual: version }, 409);
    }

    const response = await fetch(`${API}/translation/sura/${TRANSLATION_KEY}/${sura}`);
    if (!response.ok) return json({ error: "quranenc_fetch_failed", upstream_status: response.status }, 502);
    const payload = await response.json();
    const rows = payload.result;
    if (!Array.isArray(rows) || rows.length === 0) return json({ error: "empty_or_invalid_sura_response" }, 502);

    const validated = rows.map((row: Record<string, unknown>, index: number) => {
      const rowSura = Number(row.sura);
      const aya = Number(row.aya);
      if (rowSura !== sura || aya !== index + 1 ||
          typeof row.arabic_text !== "string" || !row.arabic_text.trim() ||
          typeof row.translation !== "string" || !row.translation.trim()) {
        throw new Error(`source_integrity_check_failed_at_aya_${index + 1}`);
      }
      return {
        content_type: "quran",
        source_name: "QuranEnc — Dr. Abu Bakr Muhammad Zakaria",
        source_url: `https://quranenc.com/bn/browse/bengali_zakaria/${sura}`,
        source_version: version,
        translation_key: TRANSLATION_KEY,
        sura_number: sura,
        aya_number: aya,
        arabic_text: row.arabic_text,
        bengali_translation: row.translation,
        footnotes: typeof row.footnotes === "string" ? row.footnotes : null,
        reference_text: `সূরা ${sura}, আয়াত ${aya}`,
        raw_source: row,
      };
    });

    if (op === "preview") {
      return json({
        success: true, mode: "preview_only", source_version: version,
        translation_key: TRANSLATION_KEY, sura_number: sura,
        verse_count: validated.length, first_verse: validated[0],
        last_verse_reference: validated[validated.length - 1].reference_text,
        note: "Preview does not write to the publishing queue or staging table.",
      });
    }

    const supabase = createClient(url, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await supabase
      .from("dawah_source_staging")
      .upsert(validated, {
        onConflict: "source_name,source_version,sura_number,aya_number",
        ignoreDuplicates: true,
      })
      .select("id,sura_number,aya_number,review_status");
    if (error) throw error;

    return json({
      success: true, mode: "staged_for_review", source_version: version,
      sura_number: sura, source_verses_received: validated.length,
      newly_staged: data?.length ?? 0,
      note: "Records are isolated in dawah_source_staging; none were added to the publishing queue.",
    });
  } catch (error) {
    return json({ error: "quran_import_failed", detail: String(error).slice(0, 400) }, 500);
  }
});