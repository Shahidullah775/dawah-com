import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://dawah-com.vercel.app",
  "https://dawah-com-monsurofficial71-5051.vercel.app",
  "https://dawah-com-source.vercel.app",
]);
const fallbackOrigin = "https://dawah-com-source.vercel.app";
const headersFor = (origin: string | null) => ({
  "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : fallbackOrigin,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Vary": "Origin",
});
const json = (body: unknown, status = 200, origin: string | null = null) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...headersFor(origin), "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin");
  if (req.method === "OPTIONS") return new Response("ok", { headers: headersFor(origin) });
  if (origin && !allowedOrigins.has(origin)) return json({ error: "Origin not allowed" }, 403, origin);
  if (req.method !== "GET" && req.method !== "POST") return json({ error: "Method not allowed" }, 405, origin);

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceKey) return json({ error: "Server configuration incomplete" }, 500, origin);

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token || token === authHeader) return json({ error: "Sign in required" }, 401, origin);

  const authClient = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: userData, error: userError } = await authClient.auth.getUser(token);
  if (userError || !userData.user) return json({ error: "Invalid or expired session" }, 401, origin);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: roleRows, error: roleError } = await admin.rpc("dawah_get_staff_role", { p_user_id: userData.user.id });
  const staff = Array.isArray(roleRows) ? roleRows[0] : null;
  if (roleError) return json({ error: "Unable to verify staff permissions" }, 500, origin);
  if (!staff || !["admin", "moderator"].includes(staff.role)) {
    return json({ error: "This account has no Dawah.com staff access" }, 403, origin);
  }

  if (req.method === "GET") {
    const [{ data: settingsRows, error: settingsError }, { data: dashboard, error: dashboardError }] = await Promise.all([
      admin.rpc("dawah_get_settings"),
      admin.rpc("dawah_queue_dashboard", { p_actor: userData.user.id }),
    ]);
    const settings = Array.isArray(settingsRows) ? settingsRows[0] : null;
    if (settingsError || !settings || dashboardError || !dashboard) {
      return json({ error: "Unable to load dashboard", detail: dashboardError?.message ?? settingsError?.message }, 500, origin);
    }
    const { data: stagedRows, error: stagedError } = await admin
      .from("dawah_source_staging")
      .select("id,sura_number,aya_number,arabic_text,source_arabic_text,tanzil_arabic_text,bismillah_text,arabic_source_verified,arabic_source_evidence_url,arabic_source_sha256,arabic_source_version,bengali_translation,footnotes,reference_text,source_name,source_version,translation_key,review_status,reviewed_by,reviewed_at,source_url,arabic_source")
      .eq("review_status", "pending_review")
      .order("sura_number", { ascending: true })
      .order("aya_number", { ascending: true })
      .limit(100);
    if (stagedError) return json({ error: "Unable to load source staging", detail: stagedError.message }, 500, origin);
    const hadithOffset = Math.max(0, Math.min(100000, Number(new URL(req.url).searchParams.get("hadith_offset") ?? 0) || 0));
    const { data: hadithStagedRows, error: hadithStagedError, count: hadithStagedCount } = await admin
      .from("dawah_hadith_source_staging")
      .select("id,collection,source_number,sequence_no,source_edition_number,reference_text,arabic_text,canonical_url,source_url,source_name,api_version,data_version,arabic_license,source_status,bengali_translation,translation_source,review_status,fetched_at", { count: "exact" })
      .eq("review_status", "pending_review")
      .order("collection", { ascending: true })
      .order("sequence_no", { ascending: true })
      .range(hadithOffset, hadithOffset + 99);
    // Hadith staging is optional for dashboard login. A staging read failure
    // must not block the main admin dashboard or password recovery workflow.
    const { data: hadithImportRows, error: hadithImportError } = await admin.rpc("dawah_hadith_import_status", { p_actor: userData.user.id });
    if (hadithStagedError) console.error("Hadith source staging unavailable:", hadithStagedError.message);
    if (hadithImportError) console.error("Hadith import status unavailable:", hadithImportError.message);
    return json({
      user: { id: userData.user.id, email: userData.user.email },
      role: staff.role,
      settings,
      dashboard,
      staged: stagedRows ?? [],
      hadith_staged: hadithStagedRows ?? [],
      hadith_staged_count: hadithStagedCount ?? 0,
      hadith_import_status: hadithImportRows ?? [],
    }, 200, origin);
  }

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400, origin); }

  if (body.action === "import_quran_sura") {
    const sura = Number(body.sura_number);
    if (!Number.isInteger(sura) || sura < 1 || sura > 114) return json({ error: "সূরার নম্বর ১–১১৪ হতে হবে" }, 400, origin);
    try {
      const api = "https://quranenc.com/api/v1";
      // Pinned to the verified QuranEnc Bengali Zakaria edition v1.1.1.
      // The list endpoint currently returns an incomplete filtered list at runtime.
      const sourceUrl = `${api}/translation/sura/bengali_zakaria/${sura}`;
      const response = await fetch(sourceUrl);
      if (!response.ok) return json({ error: "QuranEnc থেকে সূরার তথ্য আনা যায়নি", upstream_status: response.status }, 502, origin);
      const payload = await response.json();
      if (!Array.isArray(payload.result) || payload.result.length === 0) return json({ error: "উৎসে আয়াত পাওয়া যায়নি" }, 502, origin);
      const { data: tanzilRows, error: tanzilError } = await admin.rpc("dawah_tanzil_get_sura", { p_sura: sura });
      if (tanzilError || !Array.isArray(tanzilRows) || tanzilRows.length !== payload.result.length) {
        throw new Error("Tanzil Uthmani 1.1 reference is unavailable or incomplete for this surah");
      }
      const tanzilByAya = new Map(tanzilRows.map((item: Record<string, unknown>) => [Number(item.aya_number), item]));
      const records = payload.result.map((row: Record<string, unknown>, index: number) => {
        const aya = Number(row.aya);
        const globalSequence = Number(row.id);
        const tanzil = tanzilByAya.get(aya) as Record<string, unknown> | undefined;
        if (Number(row.sura) !== sura || aya !== index + 1 || !Number.isInteger(globalSequence) || globalSequence < 1 ||
            typeof row.arabic_text !== "string" || !row.arabic_text.trim() ||
            typeof row.translation !== "string" || !row.translation.trim() ||
            !tanzil || typeof tanzil.arabic_text !== "string" || !tanzil.arabic_text.trim()) {
          throw new Error(`আয়াতের উৎস-যাচাই ব্যর্থ: ${index + 1}`);
        }
        return {
          content_type: "quran",
          source_name: "QuranEnc — Dr. Abu Bakr Muhammad Zakaria",
          source_url: sourceUrl,
          source_version: "1.1.1",
          translation_key: "bengali_zakaria",
          sura_number: sura,
          aya_number: aya,
          arabic_text: tanzil.arabic_text,
          source_arabic_text: row.arabic_text,
          tanzil_arabic_text: tanzil.tanzil_arabic_text,
          bismillah_text: tanzil.bismillah_text,
          arabic_source: "Tanzil Quran Text (Uthmani 1.1; CC BY 3.0), verbatim source; Bismillah segmented separately",
          arabic_source_verified: true,
          arabic_source_evidence_url: tanzil.arabic_source_evidence_url,
          arabic_source_sha256: tanzil.arabic_source_sha256,
          arabic_source_version: tanzil.arabic_source_version,
          bengali_translation: row.translation,
          footnotes: typeof row.footnotes === "string" ? row.footnotes : null,
          reference_text: `সূরা ${sura}, আয়াত ${aya}`,
          raw_source: row,
        };
      });
      const { data, error } = await admin.from("dawah_source_staging").upsert(records, {
        onConflict: "source_name,source_version,sura_number,aya_number", ignoreDuplicates: true,
      }).select("id,sura_number,aya_number");
      if (error) throw error;
      await admin.rpc("dawah_log_activity", {
        p_actor: userData.user.id, p_action: "create",
        p_details: { area: "quran_source_import", sura_number: sura, received: records.length, newly_staged: data?.length ?? 0 },
      });
      return json({ imported: true, sura_number: sura, source_version: "1.1.1", source_verses_received: records.length, newly_staged: data?.length ?? 0 }, 200, origin);
    } catch (error) {
      return json({ error: "অনলাইন সংগ্রহ ব্যর্থ", detail: String(error).slice(0, 300) }, 500, origin);
    }
  }

  if (body.action === "stage_queue") {
    const stageId = String(body.id ?? "");
    const { data: staged, error: stageError } = await admin.from("dawah_source_staging").select("*").eq("id", stageId).eq("review_status", "pending_review").maybeSingle();
    if (stageError || !staged) return json({ error: "যাচাইয়ের অপেক্ষায় থাকা আয়াতটি পাওয়া যায়নি" }, 404, origin);
    const globalSequence = Number(staged.raw_source?.id);
    if (!Number.isInteger(globalSequence) || globalSequence < 1) return json({ error: "আয়াতের ধারাবাহিক ক্রমিক নম্বর যাচাই করা যায়নি" }, 409, origin);
    const { data: existing } = await admin.from("dawah_content_queue").select("id").eq("content_type", "quran").eq("sequence_no", globalSequence).maybeSingle();
    if (existing) return json({ error: "এই আয়াতের ক্রমিক নম্বর ইতিমধ্যে প্রকাশনা কিউতে আছে" }, 409, origin);
    const { data: queued, error: queueError } = await admin.from("dawah_content_queue").insert({
      content_type: "quran", source_name: "Quran", sequence_no: globalSequence,
      arabic_text: staged.arabic_text, bismillah_text: staged.bismillah_text,
      tanzil_arabic_text: staged.tanzil_arabic_text, source_arabic_text: staged.source_arabic_text,
      arabic_source_verified: staged.arabic_source_verified === true,
      arabic_source_evidence_url: staged.arabic_source_evidence_url,
      arabic_source_sha256: staged.arabic_source_sha256,
      arabic_source_version: staged.arabic_source_version,
      bengali_translation: staged.bengali_translation,
      reference_text: staged.reference_text, status: "pending_approval",
      created_by: userData.user.id,
      source_links: [...new Set([staged.source_url, staged.arabic_source_evidence_url, "https://tanzil.net/"].filter(Boolean))],
      translation_source: `QuranEnc.com — Dr. Abu Bakr Muhammad Zakaria, version ${staged.source_version} (key: ${staged.translation_key})`,
      arabic_source: staged.arabic_source,
      footnotes: staged.footnotes,
    }).select("id").single();
    if (queueError) return json({ error: "পর্যালোচনা কিউতে পাঠানো যায়নি", detail: queueError.message }, 500, origin);
    const { error: updateStageError } = await admin.from("dawah_source_staging").update({ review_status: "approved", reviewed_by: userData.user.id, reviewed_at: new Date().toISOString(), linked_queue_id: queued.id }).eq("id", stageId);
    if (updateStageError) return json({ error: "কিউতে গেছে, তবে সংগ্রহ তালিকার অবস্থা আপডেট হয়নি", queue_id: queued.id }, 500, origin);
    await admin.rpc("dawah_log_activity", {
      p_actor: userData.user.id, p_action: "create",
      p_details: { area: "quran_staging_to_review_queue", staging_id: stageId, queue_id: queued.id, sequence_no: globalSequence },
    });
    return json({ queued_for_human_approval: true, queue_id: queued.id }, 200, origin);
  }

  if (["queue_create", "queue_update", "queue_approve", "queue_reject", "queue_schedule"].includes(String(body.action))) {
    const actionMap: Record<string, string> = {
      queue_create: "create", queue_update: "update", queue_approve: "approve",
      queue_reject: "reject", queue_schedule: "schedule",
    };
    const payload = (body.payload && typeof body.payload === "object") ? body.payload as Record<string, unknown> : {};
    const { data, error } = await admin.rpc("dawah_queue_mutate", {
      p_actor: userData.user.id,
      p_action: actionMap[String(body.action)],
      p_payload: payload,
    });
    if (error) return json({ error: error.message }, 400, origin);
    if (body.action === "queue_create" && body.staging_id) {
      const queueId = (data as Record<string, unknown>)?.id;
      const stagingTable = payload.content_type === "hadith" ? "dawah_hadith_source_staging" : "dawah_source_staging";
      const { error: linkError } = await admin.from(stagingTable).update({
        review_status: "approved", reviewed_by: userData.user.id,
        reviewed_at: new Date().toISOString(), linked_queue_id: queueId,
      }).eq("id", String(body.staging_id)).eq("review_status", "pending_review");
      if (linkError) return json({ error: "কিউ তৈরি হয়েছে, তবে উৎস রেকর্ডের সঙ্গে সংযোগ করা যায়নি", queue_id: queueId, detail: linkError.message }, 500, origin);
    }
    await admin.rpc("dawah_log_activity", {
      p_actor: userData.user.id, p_action: actionMap[String(body.action)],
      p_details: { content_id: (data as Record<string, unknown>)?.id ?? null },
    });
    return json({ item: data }, 200, origin);
  }

  if (staff.role !== "admin") return json({ error: "Admin permission required" }, 403, origin);

  if (body.action === "manual_confirm_publish") {
    const payload = (body.payload && typeof body.payload === "object") ? body.payload as Record<string, unknown> : {};
    const queueId = String(payload.id ?? "");
    const facebookPostId = String(payload.facebook_post_id ?? "");
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(queueId)
        || !/^1474802262379886_[0-9]{8,}$/.test(facebookPostId)) {
      return json({ error: "একটি বৈধ কনটেন্ট ID এবং Dawah.com পেজের Facebook post ID দিন" }, 400, origin);
    }
    const { data, error } = await admin.rpc("dawah_manual_confirm_publish", {
      p_actor: userData.user.id, p_queue_id: queueId, p_facebook_post_id: facebookPostId,
    });
    if (error) return json({ error: error.message }, 400, origin);
    await admin.rpc("dawah_log_activity", {
      p_actor: userData.user.id, p_action: "publish",
      p_details: { area: "manual_facebook_publish_confirmation", queue_id: queueId, facebook_post_id: facebookPostId },
    });
    return json({ result: data }, 200, origin);
  }

  if (body.action === "update_settings") {
    const mode = body.publishing_mode;
    const automation = body.automation_enabled;
    if (!["auto", "approval"].includes(String(mode)) || typeof automation !== "boolean" || automation !== false) {
      return json({ error: "স্বয়ংক্রিয় Facebook মূল পোস্ট স্থায়ীভাবে বন্ধ; ম্যানুয়াল প্রকাশনা ব্যবহার করুন" }, 403, origin);
    }
    const { data: settingsRows, error } = await admin.rpc("dawah_update_settings", {
      p_mode: mode, p_automation_enabled: automation,
    });
    const settings = Array.isArray(settingsRows) ? settingsRows[0] : null;
    if (error || !settings) return json({ error: "Settings update failed" }, 500, origin);
    await admin.rpc("dawah_log_activity", {
      p_actor: userData.user.id, p_action: "edit", p_details: { area: "publishing_settings" },
    });
    return json({ settings }, 200, origin);
  }


  if (body.action === "update_schedule") {
    if (staff.role !== "admin") return json({ error: "শুধু অ্যাডমিন সময়সূচি পরিবর্তন করতে পারবেন" }, 403, origin);
    if (!Array.isArray(body.slots) || body.slots.length !== 4) return json({ error: "সব চারটি প্রকাশনা স্লট পাঠাতে হবে" }, 400, origin);
    const seen = new Set<string>();
    const validIds = new Set(["quran_stream", "bukhari", "dhuhr_muslim", "tirmidhi"]);
    for (const item of body.slots as Array<Record<string, unknown>>) {
      const id = String(item.id ?? "");
      const schedule = String(item.schedule_time ?? "");
      if (!validIds.has(id) || seen.has(id)) return json({ error: "অবৈধ বা পুনরাবৃত্ত স্লট পাওয়া গেছে" }, 400, origin);
      seen.add(id);
      const times = schedule.split(",");
      const expected = id === "quran_stream" ? 3 : 1;
      if (times.length !== expected || times.some(t => !/^([01]\d|2[0-3]):[0-5]\d$/.test(t.trim()))) {
        return json({ error: "সময় HH:MM ফরম্যাটে দিন; কোরআনের জন্য তিনটি সময় আবশ্যক" }, 400, origin);
      }
      if (item.enabled !== false) return json({ error: "স্বয়ংক্রিয় Facebook মূল পোস্ট স্থায়ীভাবে বন্ধ; কোনো স্লট চালু করা যাবে না" }, 403, origin);
    }
    if (seen.size !== validIds.size) return json({ error: "সব স্লট অন্তর্ভুক্ত করতে হবে" }, 400, origin);
    for (const item of body.slots as Array<Record<string, unknown>>) {
      const { error } = await admin.from("autopost_slots").update({
        schedule_time: String(item.schedule_time),
        enabled: item.enabled as boolean,
        updated_at: new Date().toISOString(),
      }).eq("id", String(item.id));
      if (error) return json({ error: "সময়সূচি সংরক্ষণ ব্যর্থ: " + error.message }, 500, origin);
    }
    await admin.rpc("dawah_log_activity", {
      p_actor: userData.user.id,
      p_action: "edit",
      p_details: { area: "publishing_schedule", slots: body.slots },
    });
    return json({ saved: true }, 200, origin);
  }

  if (body.action === "invite_moderator") {
    const email = String(body.email ?? "").trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "A valid email is required" }, 400, origin);
    const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
      redirectTo: "https://dawah-com-source.vercel.app/admin.html",
    });
    if (inviteError || !invited.user) return json({ error: inviteError?.message ?? "Invitation failed" }, 400, origin);
    const { error: assignError } = await admin.rpc("dawah_assign_moderator", { p_user_id: invited.user.id });
    if (assignError) return json({ error: "Invitation sent, but role assignment needs administrator attention" }, 500, origin);
    await admin.rpc("dawah_log_activity", {
      p_actor: userData.user.id, p_action: "role_change",
      p_details: { invited_email: email, assigned_role: "moderator" },
    });
    return json({ invited: true, email, role: "moderator" }, 200, origin);
  }

  return json({ error: "Unknown action" }, 400, origin);
});