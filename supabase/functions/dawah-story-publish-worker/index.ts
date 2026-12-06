import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const H = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-dawah-worker-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...H, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
});
function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
const validUuid = (s: string) => /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(s);
const allowedSlots = new Set(["00:00", "07:00", "11:00", "15:15", "17:30", "19:30", "22:30"]);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: H });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const expected = Deno.env.get("DAWAH_WORKER_SECRET") ?? "";
  const supplied = req.headers.get("x-dawah-worker-secret") ?? "";
  if (expected.length < 32) return json({ error: "worker_secret_not_configured" }, 503);
  if (!constantTimeEqual(supplied, expected)) return json({ error: "unauthorized" }, 401);

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return json({ error: "server_configuration_missing" }, 503);
  const supabase = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }

  try {
    if (body.op === "claim_story") {
      const slot = String(body.slot_time ?? "");
      if (!allowedSlots.has(slot)) return json({ error: "invalid_story_slot" }, 400);

      // A claim left behind after an uncertain Facebook response is never silently retried.
      await supabase.from("dawah_story_library")
        .update({
          publish_status: "needs_reconciliation",
          publish_error: "Claim expired without a confirmed Facebook result; manual reconciliation required",
          story_publish_claim_token: null,
          updated_at: new Date().toISOString(),
        })
        .eq("publish_status", "claimed")
        .lt("story_publish_claimed_at", new Date(Date.now() - 30 * 60 * 1000).toISOString());

      const now = new Date().toISOString();
      const { data: candidate, error: lookupError } = await supabase.from("dawah_story_library")
        .select("id,story_no,title_bn,story_slot_time,scheduled_at,facebook_caption_bn,source_name,source_reference,source_url,card_image_attribution,card_image_source_url,card_image_license,story_card_path")
        .eq("publish_status", "scheduled")
        .eq("review_status", "approved")
        .eq("source_verified", true)
        .eq("card_status", "ready")
        .eq("visual_review_status", "approved")
        .eq("story_slot_time", slot)
        .lte("scheduled_at", now)
        .not("story_card_path", "is", null)
        .not("story_card_sha256", "is", null)
        .not("card_image_path", "is", null)
        .not("card_image_source_url", "is", null)
        .not("card_image_license", "is", null)
        .not("card_image_attribution", "is", null)
        .order("scheduled_at", { ascending: true })
        .limit(1)
        .maybeSingle();
      if (lookupError) throw lookupError;
      if (!candidate) return json({ status: "empty", slot_time: slot });

      const claimToken = crypto.randomUUID();
      const { data: claimed, error: claimError } = await supabase.from("dawah_story_library")
        .update({
          publish_status: "claimed",
          story_publish_claim_token: claimToken,
          story_publish_claimed_at: now,
          publish_error: null,
          updated_at: now,
        })
        .eq("id", candidate.id)
        .eq("publish_status", "scheduled")
        .eq("visual_review_status", "approved")
        .select("id,story_no,facebook_caption_bn,source_name,source_reference,source_url,card_image_attribution,card_image_source_url,card_image_license,story_card_path")
        .maybeSingle();
      if (claimError) throw claimError;
      if (!claimed) return json({ status: "empty", reason: "claim_race_lost", slot_time: slot });

      const { data: signed, error: signError } = await supabase.storage
        .from("dawah-story-images").createSignedUrl(claimed.story_card_path, 900);
      if (signError || !signed?.signedUrl) throw signError ?? new Error("story_card_sign_failed");

      const attribution = [
        claimed.card_image_attribution ? "ছবির কৃতিত্ব: " + claimed.card_image_attribution : "",
        claimed.card_image_source_url ? "ছবির উৎস: " + claimed.card_image_source_url : "",
      ].filter(Boolean).join("\n");
      const caption = [claimed.facebook_caption_bn, attribution].filter(Boolean).join("\n\n");
      if (!caption.trim()) throw new Error("story_caption_missing");

      return json({
        status: "claimed",
        story_id: claimed.id,
        story_no: claimed.story_no,
        caption,
        image_url: signed.signedUrl,
        claim_token: claimToken,
      });
    }

    if (body.op === "record_story_post") {
      const storyId = String(body.story_id ?? "");
      const claimToken = String(body.claim_token ?? "");
      const postId = String(body.facebook_post_id ?? "").trim();
      if (!validUuid(storyId) || !validUuid(claimToken) || !postId) {
        return json({ error: "valid_story_id_claim_token_and_post_id_required" }, 400);
      }
      const now = new Date().toISOString();
      const { data, error } = await supabase.from("dawah_story_library")
        .update({
          publish_status: "published",
          facebook_post_id: postId,
          published_at: now,
          story_publish_claim_token: null,
          publish_error: null,
          updated_at: now,
        })
        .eq("id", storyId)
        .eq("publish_status", "claimed")
        .eq("story_publish_claim_token", claimToken)
        .select("id,story_no,publish_status,facebook_post_id,published_at,author_name,book_title")
        .maybeSingle();
      if (error) throw error;
      if (!data) return json({ error: "claim_not_found_or_already_completed" }, 409);

      // Queue the required author/book-only first comment after the Facebook post is confirmed.
      // Comment queue failure must never cause a second Facebook story post.
      const { data: commentQueue, error: commentQueueError } = await supabase.rpc(
        "dawah_enqueue_story_attribution_comment",
        { p_story_id: storyId, p_facebook_post_id: postId },
      );
      return json({
        success: true,
        story: data,
        attribution_comment_queued: !commentQueueError && commentQueue?.success === true && Number(commentQueue?.queued ?? 0) > 0,
        attribution_comment_skipped: commentQueue?.skipped ?? null,
        attribution_comment_error: commentQueueError ? String(commentQueueError.message ?? commentQueueError).slice(0, 300) : null,
      });
    }

    if (body.op === "reconcile_story_post") {
      const storyId = String(body.story_id ?? "");
      const claimToken = String(body.claim_token ?? "");
      const reason = String(body.error ?? "Facebook response was ambiguous").slice(0, 500);
      if (!validUuid(storyId) || !validUuid(claimToken)) return json({ error: "valid_story_id_and_claim_token_required" }, 400);
      const { data, error } = await supabase.from("dawah_story_library")
        .update({
          publish_status: "needs_reconciliation",
          publish_error: reason,
          story_publish_claim_token: null,
          updated_at: new Date().toISOString(),
        })
        .eq("id", storyId).eq("publish_status", "claimed").eq("story_publish_claim_token", claimToken)
        .select("id,story_no,publish_status")
        .maybeSingle();
      if (error) throw error;
      if (!data) return json({ error: "claim_not_found_or_already_completed" }, 409);
      return json({ success: true, story: data });
    }

    return json({ error: "unknown_operation" }, 400);
  } catch (error) {
    return json({ error: "story_publisher_failed", detail: String(error).slice(0, 500) }, 500);
  }
});