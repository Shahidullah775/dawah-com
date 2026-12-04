import { createClient } from "npm:@supabase/supabase-js@2.57.4";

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

function moodSuffix(mood: string | null): string {
  if (mood === "night") return "night sky, moonlit or low-light atmosphere, natural photography";
  if (mood === "dusk") return "dusk or golden-hour natural photography";
  return "daylight, soft natural light, tasteful documentary photography";
}

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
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
    .select("id,story_no,title_bn,image_search_query,image_mood,image_exclude_terms,card_attempt_count")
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
      const rawQuery = String(story.image_search_query ?? "");
      const baseQuery = rawQuery
        .replace(/\\b(no people|no human figures|no portraits|symbolic|photography|photograph|documentary|atmospheric|natural)\\b/gi, " ")
        .replace(/[;,]/g, " ")
        .replace(/\\s+/g, " ")
        .trim();
      const words = baseQuery.split(/\\s+/).filter((word) => word.length >= 3 && !["the", "and", "for", "with", "from", "into"].includes(word.toLowerCase()));
      const queryVariants = Array.from(new Set([
        baseQuery,
        words.slice(0, 4).join(" "),
        words.slice(0, 3).join(" "),
        words.slice(-2).join(" "),
        ...words,
      ].filter((q) => q.length >= 3)));

      type PhotoCandidate = { imageUrl: string; alternateImageUrl?: string; sourceUrl: string; license: string; licenseUrl: string; attribution: string };
      const commonsCandidates: PhotoCandidate[] = [];

      // Collect several reusable Commons candidates so a hotlink failure does not discard a story.
      for (const query of queryVariants) {
        const searchUrl = new URL("https://commons.wikimedia.org/w/api.php");
        searchUrl.search = new URLSearchParams({
          action: "query", format: "json", generator: "search",
          gsrsearch: query, gsrnamespace: "6", gsrlimit: "20",
          prop: "imageinfo", iiprop: "url|extmetadata", iiurlwidth: "1600",
        }).toString();
        const searchResponse = await fetch(searchUrl, {
          headers: { "User-Agent": "DawahComStoryImageBot/1.0 (licensed image retrieval)" },
        });
        if (!searchResponse.ok) continue;
        const payload = await searchResponse.json();
        const pages = Object.values(payload?.query?.pages ?? {}) as Array<Record<string, unknown>>;
        for (const page of pages) {
          const info = (page.imageinfo as Array<Record<string, unknown>> | undefined)?.[0];
          if (!info) continue;
          const pageTitle = cleanHtml(page.title);
          if (/\\.(ogv|webm|mp4|pdf)$/i.test(pageTitle)) continue;
          const meta = (info.extmetadata ?? {}) as Record<string, unknown>;
          const metadataText = [
            pageTitle,
            cleanHtml((meta.ImageDescription as Record<string, unknown> | undefined)?.value),
            cleanHtml((meta.ObjectName as Record<string, unknown> | undefined)?.value),
            cleanHtml((meta.Artist as Record<string, unknown> | undefined)?.value),
          ].join(" ").toLowerCase();
          if (hasExcludedTerm(metadataText, story.image_exclude_terms)) continue;
          const license = cleanHtml((meta.LicenseShortName as Record<string, unknown> | undefined)?.value);
          const licenseUrl = cleanHtml((meta.LicenseUrl as Record<string, unknown> | undefined)?.value);
          if (!allowedLicense(license) || !licenseUrl) continue;
          const imageUrl = String(info.thumburl ?? info.url ?? "");
          const originalImageUrl = String(info.url ?? "");
          const sourceUrl = String(info.descriptionurl ?? "");
          if (!/^https:\/\//i.test(imageUrl) || !/^https:\/\//i.test(sourceUrl)) continue;
          const artist = cleanHtml((meta.Artist as Record<string, unknown> | undefined)?.value);
          const credit = cleanHtml((meta.Credit as Record<string, unknown> | undefined)?.value);
          const attribution = [artist, credit, license, licenseUrl].filter(Boolean).join(" · ");
          if (!attribution) continue;
          commonsCandidates.push({ imageUrl, alternateImageUrl: originalImageUrl, sourceUrl, license, licenseUrl, attribution });
          if (commonsCandidates.length >= 8) break;
        }
        if (commonsCandidates.length >= 8) break;
      }

      async function tryCandidates(candidates: PhotoCandidate[]) {
        for (const candidate of candidates) {
          const urls = [candidate.imageUrl, candidate.alternateImageUrl]
            .filter((value, index, all): value is string => Boolean(value) && all.indexOf(value) === index);
          for (const imageUrl of urls) {
            const response = await fetch(imageUrl, {
              headers: { "User-Agent": "DawahComStoryImageBot/1.0 (licensed image retrieval)", "Accept": "image/*" },
            });
            if (!response.ok) continue;
            const type = (response.headers.get("content-type") ?? "").split(";")[0].toLowerCase();
            if (!["image/jpeg", "image/png", "image/webp"].includes(type)) continue;
            const data = new Uint8Array(await response.arrayBuffer());
            if (data.length < 12000 || data.length > 12 * 1024 * 1024) continue;
            return { chosen: candidate, contentType: type, bytes: data };
          }
        }
        return null;
      }

      let downloaded = await tryCandidates(commonsCandidates);

      // Openverse fallback: commercial-use CC0/CC BY/CC BY-SA/Public-Domain photographs only.
      if (!downloaded) {
        const openverseCandidates: PhotoCandidate[] = [];
        for (const query of queryVariants) {
          const openverseUrl = new URL("https://api.openverse.org/v1/images/");
          openverseUrl.search = new URLSearchParams({
            q: query,
            license: "cc0,by,by-sa,pdm",
            license_type: "commercial",
            category: "photograph",
            page_size: "20",
            extension: "jpg,jpeg,png,webp",
          }).toString();
          const response = await fetch(openverseUrl, {
            headers: { "User-Agent": "DawahComStoryImageBot/1.0 (open-license photo search)" },
          });
          if (!response.ok) continue;
          const payload = await response.json();
          for (const item of (payload?.results ?? []) as Array<Record<string, unknown>>) {
            const license = String(item.license ?? "").toLowerCase();
            if (!["cc0", "by", "by-sa", "pdm"].includes(license)) continue;
            const title = cleanHtml(item.title);
            const tags = Array.isArray(item.tags)
              ? (item.tags as Array<Record<string, unknown>>).map((tag) => cleanHtml(tag.name)).join(" ")
              : "";
            const metadataText = (title + " " + tags).toLowerCase();
            if (/ai[- ]generated|midjourney|stable diffusion|dall[ -]?e|synthetic image/.test(metadataText)) continue;
            if (hasExcludedTerm(metadataText, story.image_exclude_terms)) continue;
            const originalImageUrl = String(item.url ?? "");
            const thumbnailUrl = String(item.thumbnail ?? "");
            const sourceUrl = String(item.foreign_landing_url ?? item.detail_url ?? "");
            const licenseUrl = String(item.license_url ?? "");
            if (!/^https:\/\//i.test(originalImageUrl) || !/^https:\/\//i.test(sourceUrl) || !/^https:\/\//i.test(licenseUrl)) continue;
            let imageUrl = originalImageUrl;
            if (/^https:\/\//i.test(thumbnailUrl)) {
              const proxyUrl = new URL(thumbnailUrl);
              proxyUrl.searchParams.set("full_size", "true");
              imageUrl = proxyUrl.toString();
            }
            const version = String(item.license_version ?? "").trim();
            const licenseLabel = license === "cc0" ? "CC0" :
              license === "pdm" ? "Public Domain Mark" :
              license === "by-sa" ? "CC BY-SA" + (version ? " " + version : "") :
              "CC BY" + (version ? " " + version : "");
            const creator = cleanHtml(item.creator);
            const attribution = cleanHtml(item.attribution) ||
              [title, creator, licenseLabel, licenseUrl].filter(Boolean).join(" · ");
            if (!attribution) continue;
            openverseCandidates.push({ imageUrl, alternateImageUrl: originalImageUrl, sourceUrl, license: licenseLabel, licenseUrl, attribution });
          }
          if (openverseCandidates.length >= 12) break;
        }
        downloaded = await tryCandidates(openverseCandidates);
      }

      if (!downloaded) throw new Error("no_downloadable_wikimedia_or_openverse_photo_with_verified_license");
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

      const { error: updateError } = await supabase
        .from("dawah_story_library")
        .update({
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
        })
        .eq("id", story.id)
        .eq("review_status", "approved")
        .eq("source_verified", true);
      if (updateError) throw new Error("story_update_failed: " + updateError.message);

      results.push({ story_no: story.story_no, status: "image_licensed_and_stored", license: chosen.license, sha256: digest });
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