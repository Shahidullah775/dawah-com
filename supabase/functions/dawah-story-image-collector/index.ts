import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import {
  buildQueries, commonsCandidate, dhashFromRGBA, checkHistory, decideMood, extractConcepts, openverseCandidate,
  selectBest, canonicalImageKey,
} from "../_shared/image-intel.mjs";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-dawah-cron-token",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });

function cleanHtml(value: unknown): string {
  return String(value ?? "")
    .replace(/<[^>]*>/g, " ")
    .replace(/&nbsp;/gi, " ")
    .replace(/&amp;/gi, "&")
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/&lt;/gi, "<")
    .replace(/&gt;/gi, ">")
    .replace(/\s+/g, " ")
    .trim();
}

function allowedLicense(shortName: string): boolean {
  const value = shortName.trim().toLowerCase();
  return value === "cc0" || value.includes("public domain") || value === "pd" ||
    /^cc by(-sa)?\s+[0-9.]+$/.test(value);
}

function hasExcludedTerm(metadataText: string, terms: unknown): boolean {
  if (!Array.isArray(terms)) return false;
  const normalized = metadataText.toLowerCase();
  return (terms as unknown[]).some((term) => {
    const value = String(term ?? "").trim().toLowerCase();
    return value.length >= 3 && normalized.includes(value);
  });
}

// Optional perceptual hash. Decoding is best-effort (JPEG/PNG); WebP or decode failure yields null and the
// duplicate check then relies on canonical URL + SHA-256 only (documented limitation).
async function perceptualHash(bytes: Uint8Array, contentType: string): Promise<string | null> {
  try {
    if (contentType === "image/jpeg") {
      const jpeg = await import("npm:jpeg-js@0.4.4");
      const img = jpeg.decode(bytes, { useTArray: true, maxMemoryUsageInMB: 256 });
      return dhashFromRGBA(img.data, img.width, img.height);
    }
    if (contentType === "image/png") {
      const mod = await import("npm:upng-js@2.1.0");
      const UPNG = (mod as any).default ?? mod;
      const png = UPNG.decode(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
      const rgba = new Uint8Array(UPNG.toRGBA8(png)[0]);
      return dhashFromRGBA(rgba, png.width, png.height);
    }
  } catch (_) { /* fall through */ }
  return null;
}

function missingColumn(error: { message?: string; code?: string } | null): boolean {
  return Boolean(error && (error.code === "42703" || /column .* does not exist|schema cache/i.test(error.message ?? "")));
}

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes as unknown as BufferSource);
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return reply({ error: "server_configuration_missing" }, 503);

  const supabase = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const suppliedToken = req.headers.get("x-dawah-cron-token") ?? "";
  const { data: authorized, error: authError } = await supabase.rpc("dawah_hadith_cron_authorized", {
    p_token: suppliedToken,
  });
  if (authError || authorized !== true) return reply({ error: "unauthorized" }, 401);

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }

  if (body.action === "visual_review_queue") {
    const { data: pending, error } = await supabase
      .from("dawah_story_library")
      .select("id,story_no,title_bn,card_hook_bn,card_visual_brief,image_mood,card_image_source_url,card_image_license,card_image_attribution,card_image_path,story_card_path")
      .eq("review_status", "approved")
      .eq("source_verified", true)
      .eq("card_status", "ready")
      .eq("visual_review_status", "pending")
      .not("story_card_path", "is", null)
      .order("story_no", { ascending: true })
      .limit(10);
    if (error) return reply({ error: "visual_review_queue_failed", detail: error.message }, 500);
    const items = [];
    for (const item of pending ?? []) {
      const [card, background] = await Promise.all([
        supabase.storage.from("dawah-story-images").createSignedUrl(item.story_card_path, 1800),
        item.card_image_path
          ? supabase.storage.from("dawah-story-images").createSignedUrl(item.card_image_path, 1800)
          : Promise.resolve({ data: null, error: null }),
      ]);
      if (card.error || !card.data?.signedUrl) continue;
      items.push({
        story_id: item.id, story_no: item.story_no, title_bn: item.title_bn,
        card_hook_bn: item.card_hook_bn, card_visual_brief: item.card_visual_brief,
        image_mood: item.image_mood, card_image_source_url: item.card_image_source_url,
        card_image_license: item.card_image_license, card_image_attribution: item.card_image_attribution,
        card_url: card.data.signedUrl,
        background_url: background.data?.signedUrl ?? null,
      });
    }
    return reply({ success: true, count: items.length, items });
  }

  if (body.action === "visual_review_image") {
    const storyId = String(body.story_id ?? "");
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(storyId)) {
      return reply({ error: "valid_story_id_required" }, 400);
    }
    const { data: story, error } = await supabase
      .from("dawah_story_library")
      .select("id,story_no,title_bn,card_hook_bn,card_visual_brief,image_mood,card_image_source_url,card_image_license,card_image_attribution,story_card_path")
      .eq("id", storyId)
      .eq("card_status", "ready")
      .eq("visual_review_status", "pending")
      .maybeSingle();
    if (error || !story) return reply({ error: "story_card_not_found_for_visual_review" }, 404);
    const { data: file, error: downloadError } = await supabase.storage.from("dawah-story-images").download(story.story_card_path);
    if (downloadError || !file) return reply({ error: "story_card_download_failed" }, 502);
    const bytes = new Uint8Array(await file.arrayBuffer());
    if (bytes.length > 2 * 1024 * 1024) return reply({ error: "story_card_too_large_for_visual_review" }, 413);
    let binary = "";
    for (let i = 0; i < bytes.length; i += 0x8000) {
      binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    }
    const base64 = btoa(binary);
    return reply({
      success: true,
      story: {
        story_id: story.id, story_no: story.story_no, title_bn: story.title_bn,
        card_hook_bn: story.card_hook_bn, card_visual_brief: story.card_visual_brief,
        image_mood: story.image_mood, card_image_source_url: story.card_image_source_url,
        card_image_license: story.card_image_license, card_image_attribution: story.card_image_attribution,
      },
      data_url: "data:image/jpeg;base64," + base64,
    });
  }

  if (body.action === "approve_visual" || body.action === "reject_visual") {
    const storyId = String(body.story_id ?? "");
    const note = String(body.note ?? "").slice(0, 500);
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(storyId)) {
      return reply({ error: "valid_story_id_required" }, 400);
    }
    const approved = body.action === "approve_visual";
    const update: Record<string, unknown> = {
      visual_review_status: approved ? "approved" : "rejected",
      visual_reviewed_at: new Date().toISOString(),
      visual_review_note: note || (approved ? "Photo/card visually reviewed" : "Photo/card rejected during visual review"),
      updated_at: new Date().toISOString(),
    };
    if (!approved) {
      // Detach the rejected files but do not delete them from storage; the collector can retry with a new licensed photo.
      update.publish_status = "not_scheduled";
      update.publish_error = note || "Visual review rejected this story card";
      update.card_status = "failed";
      update.card_attempt_count = 0;
      update.card_next_retry_at = new Date().toISOString();
      update.card_image_path = null;
      update.card_image_source_url = null;
      update.card_image_license = null;
      update.card_image_attribution = null;
      update.card_image_sha256 = null;
      update.card_generated_at = null;
      update.story_card_path = null;
      update.story_card_sha256 = null;
    }
    const { data, error } = await supabase
      .from("dawah_story_library")
      .update(update)
      .eq("id", storyId)
      .eq("review_status", "approved")
      .eq("source_verified", true)
      .eq("card_status", "ready")
      .not("story_card_path", "is", null)
      .select("id,story_no,visual_review_status,publish_status,scheduled_at")
      .maybeSingle();
    if (error) return reply({ error: "visual_review_update_failed", detail: error.message }, 500);
    if (!data) return reply({ error: "story_not_ready_for_visual_review" }, 409);
    return reply({ success: true, story: data });
  }

  const { data: stories, error: listError } = await supabase
    .from("dawah_story_library")
    .select("id,story_no,title_bn,card_hook_bn,card_visual_brief,image_search_query,image_mood,image_exclude_terms,card_attempt_count")
    .eq("review_status", "approved")
    .eq("source_verified", true)
    .in("card_status", ["not_started", "failed"])
    .lt("card_attempt_count", 5)
    .lte("card_next_retry_at", new Date().toISOString())
    .is("card_image_path", null)
    .not("image_search_query", "is", null)
    .order("story_no", { ascending: true })
    .limit(4);

  if (listError) return reply({ error: "story_queue_lookup_failed", detail: listError.message }, 500);
  if (!stories?.length) return reply({ success: true, status: "no_approved_story_images_waiting" });

  // Image history from the existing story table (URL / SHA-256 already stored); dhash/category columns are
  // used when the optional migration is present and silently skipped otherwise.
  type Hist = { sourceUrl: string; imageUrl: string; sha256: string; dhash: string; category: string; creator: string; storyNo: number };
  async function loadHistory(): Promise<Hist[]> {
    let rows: Array<Record<string, unknown>> | null = null;
    const full = await supabase.from("dawah_story_library")
      .select("story_no,card_image_source_url,card_image_sha256,card_image_dhash,image_content_category,card_generated_at")
      .not("card_image_path", "is", null).order("card_generated_at", { ascending: false, nullsFirst: false }).limit(120);
    if (!full.error) rows = full.data as Array<Record<string, unknown>>;
    else if (missingColumn(full.error)) {
      const basic = await supabase.from("dawah_story_library")
        .select("story_no,card_image_source_url,card_image_sha256,card_generated_at")
        .not("card_image_path", "is", null).order("card_generated_at", { ascending: false, nullsFirst: false }).limit(120);
      rows = (basic.data as Array<Record<string, unknown>>) ?? [];
    }
    return (rows ?? []).map((r) => ({
      sourceUrl: String(r.card_image_source_url ?? ""), imageUrl: "", sha256: String(r.card_image_sha256 ?? ""),
      dhash: String(r.card_image_dhash ?? ""), category: String(r.image_content_category ?? ""), creator: "", storyNo: Number(r.story_no ?? 0),
    }));
  }
  const history = await loadHistory();

  const results: Array<Record<string, unknown>> = [];
  for (const story of stories) {
    const { error: markError } = await supabase
      .from("dawah_story_library")
      .update({
        card_status: "generating",
        visual_review_status: "pending",
        visual_reviewed_at: null,
        visual_review_note: null,
        story_card_path: null,
        story_card_sha256: null,
        card_generated_at: null,
        updated_at: new Date().toISOString(),
      })
      .eq("id", story.id)
      .eq("review_status", "approved")
      .eq("source_verified", true);
    if (markError) {
      results.push({ story_no: story.story_no, status: "claim_failed" });
      continue;
    }

    try {
      const content = {
        type: "story", title: story.title_bn, hook: story.card_hook_bn, brief: story.card_visual_brief,
        query: story.image_search_query, mood: story.image_mood, excludeTerms: story.image_exclude_terms,
      };
      const extracted = extractConcepts({ ...content, mood: (decideMood as any)({ mood: story.image_mood }) } as any);
      const queries = buildQueries(content, extracted).slice(0, 7);
      const UA = { "User-Agent": "DawahComStoryImageBot/1.0 (licensed image retrieval)" };

      // 1) Gather candidates from several distinct search concepts (Commons first, Openverse as a second pool).
      const pool = new Map<string, Record<string, any>>();
      const addCandidate = (c: Record<string, any> | null) => {
        if (!c || !/^https:\/\//i.test(c.imageUrl) || !/^https:\/\//i.test(c.sourceUrl)) return;
        const key = canonicalImageKey(c.sourceUrl) || canonicalImageKey(c.imageUrl);
        if (!pool.has(key)) pool.set(key, c);
      };
      for (const { q } of queries) {
        const searchUrl = new URL("https://commons.wikimedia.org/w/api.php");
        searchUrl.search = new URLSearchParams({
          action: "query", format: "json", generator: "search", gsrsearch: q, gsrnamespace: "6", gsrlimit: "20",
          prop: "imageinfo", iiprop: "url|size|extmetadata", iiurlwidth: "1600",
        }).toString();
        try {
          const res = await fetch(searchUrl, { headers: UA });
          if (!res.ok) continue;
          const payload = await res.json();
          for (const page of Object.values(payload?.query?.pages ?? {}) as Array<Record<string, unknown>>) addCandidate(commonsCandidate(page, cleanHtml));
        } catch (_) { /* one failed search must not fail the story */ }
      }
      for (const { q } of queries.slice(0, 4)) {
        const ov = new URL("https://api.openverse.org/v1/images/");
        ov.search = new URLSearchParams({ q, license: "cc0,by,by-sa,pdm", license_type: "commercial", category: "photograph", page_size: "20", extension: "jpg,jpeg,png,webp" }).toString();
        try {
          const res = await fetch(ov, { headers: UA });
          if (!res.ok) continue;
          const payload = await res.json();
          for (const item of (payload?.results ?? []) as Array<Record<string, unknown>>) {
            const c = openverseCandidate(item, cleanHtml);
            const thumb = String(c.thumbnailUrl ?? "");
            if (/^https:\/\//i.test(thumb)) { const u = new URL(thumb); u.searchParams.set("full_size", "true"); c.imageUrl = u.toString(); }
            addCandidate(c);
          }
        } catch (_) { /* continue */ }
      }

      // 2) Score for semantic relevance / licence / quality / mood, reject unsuitable, apply history.
      const selection = selectBest([...pool.values()], extracted, history, { category: extracted.category });
      const ranked = (selection.evaluated as Array<Record<string, any>>).filter((e) => e.accepted).sort((a, b) => b.score - a.score);
      if (!ranked.length) {
        throw new Error("no_suitable_image: " + JSON.stringify(selection.log).slice(0, 380));
      }

      // 3) Download best-first; verify bytes (SHA-256 + perceptual hash) against history before committing.
      type Downloaded = { chosen: Record<string, any>; contentType: string; bytes: Uint8Array; dhash: string | null; score: number };
      let downloaded: Downloaded | null = null;
      const skipped: string[] = [];
      for (const entry of ranked.slice(0, 6)) {
        const candidate = entry.candidate as Record<string, any>;
        const urls = [candidate.imageUrl, candidate.originalUrl].filter((v, i, all): v is string => Boolean(v) && all.indexOf(v) === i);
        let got: { contentType: string; bytes: Uint8Array } | null = null;
        for (const imageUrl of urls) {
          try {
            const response = await fetch(imageUrl, { headers: { ...UA, Accept: "image/*" } });
            if (!response.ok) continue;
            const type = (response.headers.get("content-type") ?? "").split(";")[0].toLowerCase();
            if (!["image/jpeg", "image/png", "image/webp"].includes(type)) continue;
            const data = new Uint8Array(await response.arrayBuffer());
            if (data.length < 12000 || data.length > 12 * 1024 * 1024) continue;
            got = { contentType: type, bytes: data }; break;
          } catch (_) { /* try next URL */ }
        }
        if (!got) { skipped.push("download_failed"); continue; }
        const sha = await sha256Hex(got.bytes);
        const dh = await perceptualHash(got.bytes, got.contentType);
        const dup = checkHistory({ ...candidate, sha256: sha, dhash: dh ?? "" }, history, { category: extracted.category });
        if (dup.duplicate) { skipped.push(dup.kind); continue; }
        downloaded = { chosen: candidate, contentType: got.contentType, bytes: got.bytes, dhash: dh, score: entry.score };
        break;
      }
      const selectionLog = { ...selection.log, queries: queries.map((x) => x.q), skipped_after_download: skipped, perceptual_hash: downloaded?.dhash ? "dhash64" : "unavailable_for_this_file" };

      if (!downloaded) throw new Error("no_downloadable_non_duplicate_photo_after_selection: " + JSON.stringify(selectionLog).slice(0, 380));
      const { chosen, contentType, bytes } = downloaded;
            const digest = await sha256Hex(bytes);
      const ext = contentType === "image/png" ? "png" : contentType === "image/webp" ? "webp" : "jpg";
      const path = `stories/${story.story_no}/${digest}.${ext}`;
      const { error: uploadError } = await supabase.storage.from("dawah-story-images").upload(path, bytes, {
        contentType,
        upsert: true,
        cacheControl: "31536000",
      });
      if (uploadError) throw new Error("storage_upload_failed: " + uploadError.message);

      const baseUpdate: Record<string, unknown> = {
        card_image_path: path,
        card_image_source_url: chosen.sourceUrl,
        card_image_license: chosen.license + " — " + chosen.licenseUrl,
        card_image_attribution: chosen.attribution,
        card_image_sha256: digest,
        card_status: "queued",
        card_attempt_count: Number(story.card_attempt_count ?? 0) + 1,
        card_next_retry_at: null,
        card_generated_at: new Date().toISOString(),
        publish_error: null,
        updated_at: new Date().toISOString(),
      };
      const intelUpdate = {
        ...baseUpdate,
        image_content_category: extracted.category,
        image_selection_score: downloaded.score,
        image_selection_log: selectionLog,
        card_image_dhash: downloaded.dhash,
        card_image_provider: chosen.provider ?? null,
      };
      const guard = (q: any) => q.eq("id", story.id).eq("review_status", "approved").eq("source_verified", true);
      let { error: updateError } = await guard(supabase.from("dawah_story_library").update(intelUpdate));
      if (missingColumn(updateError)) {
        // Optional migration not applied yet: keep working with the original columns.
        ({ error: updateError } = await guard(supabase.from("dawah_story_library").update(baseUpdate)));
      }
      if (updateError) throw new Error("story_update_failed: " + updateError.message);

      history.unshift({ sourceUrl: chosen.sourceUrl, imageUrl: chosen.imageUrl, sha256: digest, dhash: downloaded.dhash ?? "", category: extracted.category, creator: String(chosen.creator ?? ""), storyNo: Number(story.story_no) });
      results.push({ story_no: story.story_no, status: "image_licensed_and_stored", license: chosen.license, sha256: digest, category: extracted.category, score: downloaded.score });
    } catch (error) {
      const detail = String(error).slice(0, 500);
      const attemptCount = Number(story.card_attempt_count ?? 0) + 1;
      const backoffMinutes = [15, 30, 60, 180, 360][Math.min(attemptCount - 1, 4)];
      await supabase.from("dawah_story_library")
        .update({
          card_status: "failed",
          card_attempt_count: attemptCount,
          card_next_retry_at: attemptCount >= 5 ? null : new Date(Date.now() + backoffMinutes * 60_000).toISOString(),
          publish_error: detail,
          updated_at: new Date().toISOString(),
        })
        .eq("id", story.id);
      results.push({ story_no: story.story_no, status: "failed", detail });
    }
  }

  return reply({ success: true, processed: results.length, results });
});