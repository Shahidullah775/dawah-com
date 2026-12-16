import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-dawah-worker-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}
function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const storySlots: Record<string, string> = {
  story_0000: "00:00",
  story_0700: "07:00",
  story_1100: "11:00",
  story_1515: "15:15",
  story_1730: "17:30",
  story_1930: "19:30",
  story_2230: "22:30",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const expected = Deno.env.get("DAWAH_WORKER_SECRET") ?? "";
  if (expected.length < 32) return json({ error: "worker_secret_not_configured" }, 503);
  const supplied = req.headers.get("x-dawah-worker-secret") ?? "";
  if (!constantTimeEqual(supplied, expected)) return json({ error: "unauthorized" }, 401);
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return json({ error: "server_configuration_missing" }, 503);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }
  const supabase = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const op = body.op;
    if (op === "claim") {
      const slotId = String(body.slot_id ?? "");
      const storyTime = storySlots[slotId];
      if (storyTime) {
        const { data: automationEnabled, error: automationGateError } = await supabase.rpc("dawah_story_automation_enabled");
        if (automationGateError) throw automationGateError;
        if (automationEnabled !== true) return json({ status: "paused", reason: "automation_disabled" });
        const now = new Date().toISOString();
        await supabase.from("dawah_story_library")
          .update({
            publish_status: "needs_reconciliation",
            publish_error: "Story claim expired without a confirmed Facebook result; manual reconciliation required",
            story_publish_claim_token: null,
            updated_at: now,
          })
          .eq("publish_status", "claimed")
          .lt("story_publish_claimed_at", new Date(Date.now() - 30 * 60 * 1000).toISOString());

        const { data: langData } = await supabase.rpc("dawah_story_language");
        const english = langData === "en";
        let candidateQuery = supabase.from("dawah_story_library")
          .select("id,story_no,scheduled_at,story_text_bn,facebook_caption_bn,story_text_en,facebook_caption_en,en_status,story_card_path_en")
          .eq("publish_status", "scheduled")
          .eq("review_status", "approved")
          .eq("source_verified", true)
          .eq("card_status", "ready")
          .eq("visual_review_status", "approved")
          .eq("story_slot_time", storyTime)
          .lte("scheduled_at", now)
          .not("story_card_path", "is", null)
          .order("scheduled_at", { ascending: true })
          .limit(1);
        if (english) candidateQuery = candidateQuery.eq("en_status", "ready").not("story_card_path_en", "is", null).not("facebook_caption_en", "is", null);
        const { data: candidate, error: lookupError } = await candidateQuery.maybeSingle();
        if (lookupError) throw lookupError;
        if (!candidate) return json({ status: "empty" });

        // Legacy first 30 stories remain untouched; newly added stories must be full-length (>= 150 words)
        // and the Facebook caption must begin with the complete story text.
        if (Number(candidate.story_no) > 30) {
          const storyText = String((english ? candidate.story_text_en : candidate.story_text_bn) ?? "").trim();
          const captionText = String((english ? candidate.facebook_caption_en : candidate.facebook_caption_bn) ?? "").trim();
          const wordCount = storyText ? storyText.split(/\s+/).filter(Boolean).length : 0;
          if (!storyText || !captionText.startsWith(storyText) || wordCount < 150) {
            return json({ status: "blocked", reason: "new_story_must_have_at_least_150_words_and_caption_must_start_with_full_story", story_no: candidate.story_no, word_count: wordCount });
          }
        }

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
          .select("id,story_no")
          .maybeSingle();
        if (claimError) throw claimError;
        if (!claimed) return json({ status: "empty" });
        return json({
          status: "claimed",
          queue_id: claimed.id,
          claim_token: claimToken,
          external_post_id: null,
          content_type: "story",
          story_no: claimed.story_no,
        });
      }

      const allowed = new Set(["quran_stream", "bukhari", "dhuhr_muslim", "tirmidhi"]);
      if (!allowed.has(slotId)) return json({ error: "invalid_slot_id" }, 400);
      const { data, error } = await supabase.rpc("dawah_worker_claim", { p_slot_id: slotId });
      if (error) throw error;
      return json(data ?? { status: "empty" });
    }

    if (op === "claim_comment") {
      const { data, error } = await supabase.rpc("dawah_worker_claim_comment_job");
      if (error) throw error;
      return json(data ?? { status: "empty" });
    }
    if (op === "finish_comment") {
      const jobId = String(body.job_id ?? "");
      const commentId = String(body.facebook_comment_id ?? "");
      const errorMessage = body.error_message == null ? null : String(body.error_message).slice(0, 1000);
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(jobId)) {
        return json({ error: "valid_job_id_required" }, 400);
      }
      const { data, error } = await supabase.rpc("dawah_worker_finish_comment_job", {
        p_job_id: jobId, p_comment_id: commentId || null, p_error: errorMessage,
      });
      if (error) throw error;
      return json({ success: data === true });
    }

    const queueId = String(body.queue_id ?? "");
    const claimToken = String(body.claim_token ?? "");
    if (!uuidPattern.test(queueId) || !uuidPattern.test(claimToken)) {
      return json({ error: "valid_queue_id_and_claim_token_required" }, 400);
    }

    if (op === "record_post") {
      const postId = String(body.facebook_post_id ?? "").trim();
      if (!postId) return json({ error: "facebook_post_id_required" }, 400);

      const { data: story, error: storyLookupError } = await supabase.from("dawah_story_library")
        .select("id,card_image_attribution,card_image_source_url,card_image_license,source_verified")
        .eq("id", queueId)
        .eq("publish_status", "claimed")
        .eq("story_publish_claim_token", claimToken)
        .maybeSingle();
      if (storyLookupError) throw storyLookupError;
      if (story) {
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
          .eq("id", queueId)
          .eq("publish_status", "claimed")
          .eq("story_publish_claim_token", claimToken)
          .select("id,story_no,publish_status,facebook_post_id")
          .maybeSingle();
        if (error) throw error;
        let attributionCommentQueued = false;
        let attributionCommentError: string | null = null;
        if (data && story.source_verified === true && story.card_image_source_url &&
            story.card_image_license && story.card_image_attribution) {
          const { data: queued, error: queueError } = await supabase.rpc("dawah_enqueue_story_attribution_comment", {
            p_story_id: queueId,
            p_facebook_post_id: postId,
          });
          attributionCommentQueued = !queueError && queued?.success === true;
          if (queueError) attributionCommentError = String(queueError.message ?? queueError).slice(0, 300);
        }
        return json({ success: !!data, story: data, attribution_comment_queued: attributionCommentQueued, attribution_comment_error: attributionCommentError });
      }

      const { data, error } = await supabase.rpc("dawah_worker_record_post", {
        p_queue_id: queueId, p_claim_token: claimToken, p_facebook_post_id: postId,
      });
      if (error) throw error;
      return json({ success: data === true });
    }

    if (op === "record_comment") {
      const commentNumber = Number(body.comment_number);
      const commentId = String(body.facebook_comment_id ?? "");
      if (!Number.isInteger(commentNumber) || commentNumber < 1 || commentNumber > 5) {
        return json({ error: "comment_number_must_be_between_1_and_5" }, 400);
      }
      if (!commentId.trim()) return json({ error: "facebook_comment_id_required" }, 400);
      const { data, error } = await supabase.rpc("dawah_worker_record_comment", {
        p_queue_id: queueId, p_claim_token: claimToken,
        p_comment_number: commentNumber, p_facebook_comment_id: commentId,
      });
      if (error) throw error;
      return json({ success: data === true });
    }

    if (op === "confirm") {
      const slotId = String(body.slot_id ?? "");
      const postId = String(body.facebook_post_id ?? "");
      if (storySlots[slotId]) {
        const { data, error } = await supabase.from("dawah_story_library")
          .select("id,facebook_post_id,publish_status")
          .eq("id", queueId)
          .eq("publish_status", "published")
          .eq("facebook_post_id", postId)
          .maybeSingle();
        if (error) throw error;
        return data ? json({ success: true, story: true }) : json({ success: false, error: "story_publish_not_confirmed" }, 409);
      }
      const { data, error } = await supabase.rpc("dawah_confirm_publish", {
        p_queue_id: queueId, p_slot_id: slotId, p_facebook_post_id: postId,
      });
      if (error) throw error;
      return json(data);
    }

    if (op === "release") {
      const message = String(body.error_message ?? "Publishing attempt failed").slice(0, 1000);
      const outcome = body.outcome == null ? null : String(body.outcome);
      if (outcome !== null && !["not_attempted", "failed_definitive", "ambiguous"].includes(outcome)) {
        return json({ error: "invalid_release_outcome" }, 400);
      }
      const { data: story, error: storyLookupError } = await supabase.from("dawah_story_library")
        .select("id")
        .eq("id", queueId)
        .eq("publish_status", "claimed")
        .eq("story_publish_claim_token", claimToken)
        .maybeSingle();
      if (storyLookupError) throw storyLookupError;
      if (story) {
        const nextStatus = outcome === "ambiguous" ? "needs_reconciliation" : "scheduled";
        const { data, error } = await supabase.from("dawah_story_library")
          .update({
            publish_status: nextStatus,
            publish_error: message,
            story_publish_claim_token: null,
            story_publish_claimed_at: null,
            updated_at: new Date().toISOString(),
          })
          .eq("id", queueId).eq("publish_status", "claimed").eq("story_publish_claim_token", claimToken)
          .select("id,publish_status")
          .maybeSingle();
        if (error) throw error;
        return json({ success: !!data, story: data });
      }
      const { data, error } = await supabase.rpc("dawah_worker_release", {
        p_queue_id: queueId, p_claim_token: claimToken, p_error: message, p_outcome: outcome,
      });
      if (error) throw error;
      return json({ success: data === true });
    }

    return json({ error: "unknown_operation" }, 400);
  } catch (error) {
    return json({ error: "worker_operation_failed", detail: String(error).slice(0, 500) }, 500);
  }
});
// Story photo metadata filtering is isolated in the collector; this worker retains its global automation gate.
