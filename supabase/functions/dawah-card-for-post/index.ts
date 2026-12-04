// Read-only helper for the Facebook publisher (Make). Supports both verified Quran/Hadith cards and approved story photo cards.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const H = { "Content-Type": "application/json", "Cache-Control": "no-store" };
const ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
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

  // Story branch: same queue_id/claim_token contract as the existing publisher.
  const { data: story, error: storyError } = await admin.from("dawah_story_library")
    .select("id,story_no,review_status,source_verified,visual_review_status,card_status,story_card_path,facebook_caption_bn,card_image_attribution,card_image_source_url,card_image_license")
    .eq("id", queueId)
    .eq("publish_status", "claimed")
    .eq("story_publish_claim_token", claimToken)
    .maybeSingle();
  if (storyError) return out({ error: "story_lookup_failed" }, 502);
  if (story) {
    if (story.review_status !== "approved" || story.source_verified !== true ||
        story.card_status !== "ready" || story.visual_review_status !== "approved" || !story.story_card_path || !story.facebook_caption_bn) {
      return out({ has_card: false, error: "approved_verified_story_card_required" }, 409);
    }
    const { data: signed, error: signError } = await admin.storage.from("dawah-story-images").createSignedUrl(story.story_card_path, 3600);
    if (signError || !signed?.signedUrl) return out({ has_card: false, error: "story_card_sign_failed" }, 502);
    const attribution = [
      story.card_image_attribution ? "ছবির কৃতিত্ব: " + story.card_image_attribution : "",
      story.card_image_source_url ? "ছবির উৎস: " + story.card_image_source_url : "",
    ].filter(Boolean).join("\n");
    const caption = [String(story.facebook_caption_bn).trim(), attribution].filter(Boolean).join("\n\n");
    return out({
      has_card: true, story: true, story_no: story.story_no, caption,
      image_url: signed.signedUrl, expires_in: 3600,
      image_license: story.card_image_license,
    });
  }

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