// Card automation API: existing Quran/Hadith flow plus a separate licensed-story-photo flow.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const CARD_BUCKET = "dawah-cards";
const STORY_BUCKET = "dawah-story-images";
const ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const H = { "content-type": "application/json", "cache-control": "no-store" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: H });
function eq(a: string, b: string) {
  if (a.length !== b.length) return false;
  let r = 0; for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i); return r === 0;
}
Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  const secret = Deno.env.get("DAWAH_CARD_AUTO_SECRET") ?? "";
  const got = req.headers.get("x-dawah-auto-secret") ?? "";
  if (secret.length < 24 || !eq(secret, got)) return json({ error: "unauthorized" }, 401);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  let b: any; try { b = await req.json(); } catch { return json({ error: "bad_json" }, 400); }
  try {
    if (b.action === "pending") {
      const { data, error } = await admin.rpc("dawah_auto_card_pending", { p_limit: Math.min(Number(b.limit) || 3, 5) });
      if (error) throw error; return json({ items: data });
    }
    if (b.action === "upload_url") {
      if (!ID_RE.test(String(b.content_id)) || !["png", "jpg"].includes(b.ext)) return json({ error: "bad_input" }, 400);
      const path = `cards/${b.content_id}/${crypto.randomUUID()}.${b.ext}`;
      const { data, error } = await admin.storage.from(CARD_BUCKET).createSignedUploadUrl(path);
      if (error || !data) throw error ?? new Error("upload_url");
      return json({ path, token: data.token });
    }
    if (b.action === "commit") {
      if (!ID_RE.test(String(b.content_id))) return json({ error: "bad_input" }, 400);
      const { data, error } = await admin.rpc("dawah_auto_card_commit", {
        p_content_id: b.content_id, p_png_path: b.png_path, p_jpg_path: b.jpg_path,
        p_expected_hash: b.hash, p_gate: b.gate ?? {},
      });
      if (error) return json({ error: "commit_refused", detail: error.message }, 422);
      return json(data);
    }

    if (b.action === "story_pending") {
      const limit = Math.max(1, Math.min(Number(b.limit) || 2, 5));
      const { data: rows, error } = await admin.from("dawah_story_library")
        .select("id,story_no,title_bn,card_hook_bn,card_visual_brief,image_search_query,card_image_path,card_image_sha256,card_image_source_url,card_image_license,card_image_attribution,image_mood,source_verified,review_status,visual_review_status,facebook_caption_bn,story_text_bn,lesson_bn,source_name,source_reference")
        .eq("review_status", "approved").eq("source_verified", true)
        .in("card_status", ["queued", "failed"])
        .not("card_image_path", "is", null).is("story_card_path", null)
        .order("story_no", { ascending: true }).limit(limit);
      if (error) throw error;
      const items = [];
      for (const row of rows ?? []) {
        const { data: signed, error: signError } = await admin.storage.from(STORY_BUCKET).createSignedUrl(row.card_image_path, 900);
        if (signError || !signed?.signedUrl) throw signError ?? new Error("story_image_sign_failed");
        items.push({ ...row, background_url: signed.signedUrl });
      }
      return json({ items });
    }
    if (b.action === "story_upload_url") {
      const storyId = String(b.story_id ?? "");
      if (!ID_RE.test(storyId) || b.ext !== "jpg") return json({ error: "bad_input" }, 400);
      const path = `story-cards/${storyId}/${crypto.randomUUID()}.jpg`;
      const { data, error } = await admin.storage.from(STORY_BUCKET).createSignedUploadUrl(path);
      if (error || !data) throw error ?? new Error("story_upload_url");
      return json({ path, token: data.token, bucket: STORY_BUCKET });
    }
    if (b.action === "story_commit") {
      const storyId = String(b.story_id ?? "");
      const cardPath = String(b.card_path ?? "");
      const gate = b.gate ?? {};
      if (!ID_RE.test(storyId) || !cardPath.startsWith(`story-cards/${storyId}/`) ||
          !/^[a-f0-9]{64}$/i.test(String(b.sha256 ?? ""))) return json({ error: "bad_input" }, 400);
      const required = ["ok","source_verified","license_valid","hook_nonempty","no_truncation","bengali_font_loaded","visual_brief_present"];
      if (!required.every((key) => gate[key] === true)) return json({ error: "story_card_gate_failed" }, 422);
      const reviewedAt = new Date().toISOString();
      const { data, error } = await admin.from("dawah_story_library")
        .update({
          story_card_path: cardPath,
          story_card_sha256: String(b.sha256).toLowerCase(),
          card_status: "ready",
          // Automated review replaces per-story manual approval only after the
          // renderer's full gate passes and the selected image has reusable
          // rights evidence plus attribution metadata.
          visual_review_status: "approved",
          visual_reviewed_at: reviewedAt,
          visual_review_note: "Automated gate passed: verified source, reusable image license and attribution, complete Bengali card, font loaded, no truncation, and visual brief present.",
          card_generated_at: reviewedAt,
          publish_error: null,
          updated_at: reviewedAt,
        })
        .eq("id", storyId).eq("review_status", "approved").eq("source_verified", true)
        .not("card_image_path", "is", null)
        .not("card_image_source_url", "is", null)
        .not("card_image_license", "is", null)
        .not("card_image_attribution", "is", null)
        .in("card_status", ["queued","failed"])
        .select("id,story_no,card_status,visual_review_status,publish_status,scheduled_at").maybeSingle();
      if (error) throw error;
      if (!data) return json({ error: "story_not_eligible_for_card_commit" }, 409);
      return json({ success: true, story: data });
    }
    if (b.action === "story_en_pending") {
      const { data: rows, error } = await admin.rpc("dawah_story_en_card_candidates", { p_limit: Math.max(1, Math.min(Number(b.limit) || 2, 3)) });
      if (error) throw error;
      const items = [];
      for (const row of rows ?? []) {
        const { data: meta, error: metaError } = await admin.from("dawah_story_library")
          .select("title_bn,card_hook_bn,card_visual_brief,image_search_query,card_image_sha256,image_mood")
          .eq("id", row.id).maybeSingle();
        if (metaError || !meta) throw metaError ?? new Error("story_meta_missing");
        const { data: signed, error: signError } = await admin.storage.from(STORY_BUCKET).createSignedUrl(row.card_image_path, 900);
        if (signError || !signed?.signedUrl) throw signError ?? new Error("story_image_sign_failed");
        items.push({ ...meta, ...row, background_url: signed.signedUrl });
      }
      return json({ items });
    }
    if (b.action === "story_en_upload_url") {
      const storyId = String(b.story_id ?? "");
      if (!ID_RE.test(storyId) || b.ext !== "jpg") return json({ error: "bad_input" }, 400);
      const path = `story-cards-en/${storyId}/${crypto.randomUUID()}.jpg`;
      const { data, error } = await admin.storage.from(STORY_BUCKET).createSignedUploadUrl(path);
      if (error || !data) throw error ?? new Error("story_en_upload_url");
      return json({ path, token: data.token, bucket: STORY_BUCKET });
    }
    if (b.action === "story_en_commit") {
      const storyId = String(b.story_id ?? "");
      if (!ID_RE.test(storyId) || !/^[a-f0-9]{64}$/i.test(String(b.sha256 ?? ""))) return json({ error: "bad_input" }, 400);
      const { data, error } = await admin.rpc("dawah_story_en_card_commit", {
        p_story_id: storyId, p_path: String(b.card_path ?? ""), p_sha256: String(b.sha256).toLowerCase(),
        p_gate: b.gate ?? {}, p_title: String(b.title ?? ""), p_hook: String(b.hook ?? ""),
      });
      if (error) return json({ error: "commit_refused", detail: error.message }, 422);
      return json(data);
    }
    if (b.action === "story_fail") {
      const storyId = String(b.story_id ?? "");
      if (!ID_RE.test(storyId)) return json({ error: "bad_input" }, 400);
      const { error } = await admin.from("dawah_story_library")
        .update({ card_status: "failed", publish_error: String(b.error ?? "Story card render failed").slice(0, 500), updated_at: new Date().toISOString() })
        .eq("id", storyId).eq("review_status", "approved").eq("source_verified", true)
        .in("card_status", ["queued","failed"]);
      if (error) throw error;
      return json({ success: true });
    }
    return json({ error: "unknown_action" }, 400);
  } catch (e) { return json({ error: "server", detail: String((e as Error).message ?? e).slice(0,500) }, 500); }
});