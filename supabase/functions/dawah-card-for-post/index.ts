// Read-only helper for the Facebook publisher (Make). It returns a signed URL for a source-verified approved card
// and a caption that preserves the Bengali translation verbatim.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const H = { "Content-Type": "application/json", "Cache-Control": "no-store" };
const ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TANZIL_SHA256 = "ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af";
const out = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: H });

function safeEqual(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

function formatReference(s: string) {
  const bn = "০১২৩৪৫৬৭৮৯";
  return s.trim().replace(/[0-9]/g, (d) => bn[Number(d)]).replace(/\s*[,،]\s*(?=আয়াত)/, " · ").replace(/\s+/g, " ");
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return out({ error: "method_not_allowed" }, 405);
  const expected = Deno.env.get("DAWAH_WORKER_SECRET") ?? "";
  if (!safeEqual(req.headers.get("x-dawah-worker-secret") ?? "", expected)) return out({ error: "unauthorized" }, 401);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return out({ error: "invalid_json" }, 400); }
  const queueId = String(body.queue_id ?? "");
  const claimToken = String(body.claim_token ?? "");
  if (!ID_RE.test(queueId) || !ID_RE.test(claimToken)) {
    return out({ error: "valid_queue_id_and_claim_token_required" }, 400);
  }

  const url = Deno.env.get("SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return out({ error: "server_configuration_incomplete" }, 500);
  const admin = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data, error } = await admin.rpc("dawah_worker_card_for_queue", { p_queue_id: queueId });
  if (error) return out({ error: "lookup_failed" }, 502);
  if (!data || !data.png_path) return out({ has_card: false });
  if (data.arabic_source_verified !== true || !data.arabic_source_evidence_url) {
    return out({ has_card: false, error: "verified_arabic_source_required" }, 409);
  }
  if (data.content_type === "quran" &&
      (data.arabic_source_version !== "Uthmani 1.1" || data.arabic_source_sha256 !== TANZIL_SHA256)) {
    return out({ has_card: false, error: "pinned_tanzil_source_verification_required" }, 409);
  }
  if (!["quran", "hadith"].includes(String(data.content_type ?? ""))) {
    return out({ has_card: false, error: "unsupported_content_type" }, 409);
  }

  const { data: signed, error: signError } = await admin.storage.from("dawah-cards").createSignedUrl(data.png_path, 3600);
  if (signError || !signed?.signedUrl) return out({ has_card: false, error: "sign_failed" }, 502);

  const { data: marked, error: markError } = await admin.rpc("dawah_worker_mark_card_url_issued", {
    p_queue_id: queueId, p_claim_token: claimToken, p_card_id: data.card_id,
  });
  if (markError || marked !== true) return out({ has_card: false, error: "card_claim_not_current" }, 409);

  // Keep every approved Bengali translation verbatim. Hadith captions follow the
  // requested order: complete Arabic narration, Bengali translation, then reference only.
  const reference = formatReference(String(data.reference ?? ""));
  const arabic = String(data.arabic ?? "").trim();
  const bengali = String(data.bengali ?? "").trim();
  const translationCredit = String(data.translation_source ?? "").trim();

  if (!reference || !bengali || (data.content_type === "hadith" && !arabic)) {
    return out({ has_card: false, error: "caption_source_fields_missing" }, 409);
  }

  const caption = data.content_type === "hadith"
    ? [arabic, bengali, reference].join("\n\n")
    : [bengali, reference, translationCredit ? "প্রাথমিক অনুবাদের উৎস: " + translationCredit : ""]
        .filter(Boolean).join("\n\n");

  return out({
    has_card: true, caption, card_id: data.card_id, size_key: data.size_key,
    image_url: signed.signedUrl, expires_in: 3600,
    translation_preserved_verbatim: true, footnote_markers_preserved: true,
    arabic_in_caption: data.content_type === "hadith",
    caption_format: data.content_type === "hadith" ? "arabic_bengali_reference" : "bengali_reference_credit",
  });
});
