// Posts photocards and comments to the Facebook Page directly from Supabase (no Make credits).
// It reuses the exact claim/record/confirm/release operations of dawah-autopost-worker, so every safety rule
// (claim tokens, ambiguous-outcome quarantine, automation gates) stays the same. Nothing is claimed unless the
// Page access token secret (FB_PAGE_ACCESS_TOKEN) is configured.
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const GRAPH = "https://graph.facebook.com/v21.0";
const PAGE_ID = Deno.env.get("FB_PAGE_ID") ?? "1474802262379886";
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json; charset=utf-8" } });

const SLOTS = new Set([
  "quran_stream", "bukhari", "dhuhr_muslim", "tirmidhi",
  "story_0000", "story_0700", "story_1100", "story_1515", "story_1730", "story_1930", "story_2230",
]);

async function worker(op: Record<string, unknown>) {
  const base = Deno.env.get("SUPABASE_URL")!;
  const res = await fetch(`${base}/functions/v1/dawah-autopost-worker`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-dawah-worker-secret": Deno.env.get("DAWAH_WORKER_SECRET") ?? "" },
    body: JSON.stringify(op),
  });
  const data = await res.json().catch(() => ({}));
  return { ok: res.ok, data };
}

async function graphPost(path: string, params: Record<string, string>, token: string) {
  const form = new URLSearchParams({ ...params, access_token: token });
  try {
    const res = await fetch(`${GRAPH}/${path}`, { method: "POST", body: form, signal: AbortSignal.timeout(40000) });
    const data = await res.json().catch(() => ({}));
    if (res.ok && !data?.error) return { kind: "ok" as const, data };
    // 4xx with a Graph error object = Facebook rejected the request, nothing was created.
    if (res.status >= 400 && res.status < 500 && data?.error) {
      return { kind: "rejected" as const, detail: `${data.error.code ?? ""} ${String(data.error.message ?? "").slice(0, 300)}` };
    }
    return { kind: "ambiguous" as const, detail: `http_${res.status}` };
  } catch (e) {
    return { kind: "ambiguous" as const, detail: String(e).slice(0, 200) };
  }
}

async function publishSlot(slotId: string, token: string) {
  const claim = await worker({ op: "claim", slot_id: slotId });
  const c = claim.data as Record<string, unknown>;
  if (!claim.ok || c.status !== "claimed") return { slot_id: slotId, status: c.status ?? "no_claim", reason: c.reason ?? c.error ?? null };
  const ref = { queue_id: c.queue_id, claim_token: c.claim_token };

  if (c.external_post_id) { // a Facebook post already exists for this claim: only record + confirm
    await worker({ op: "record_post", ...ref, facebook_post_id: c.external_post_id });
    const done = await worker({ op: "confirm", ...ref, slot_id: slotId, facebook_post_id: c.external_post_id });
    return { slot_id: slotId, status: "reused_existing_post", confirmed: done.ok };
  }

  const base = Deno.env.get("SUPABASE_URL")!;
  const cardRes = await fetch(`${base}/functions/v1/dawah-card-for-post`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-dawah-worker-secret": Deno.env.get("DAWAH_WORKER_SECRET") ?? "" },
    body: JSON.stringify({ queue_id: c.queue_id, claim_token: c.claim_token }),
  });
  const card = await cardRes.json().catch(() => ({}));
  if (!cardRes.ok || !card?.image_url || !card?.caption) {
    await worker({ op: "release", ...ref, error_message: "Card URL lookup failed (direct publisher); no Facebook call was made.", outcome: "not_attempted" });
    return { slot_id: slotId, status: "released_no_card" };
  }

  const post = await graphPost(`${PAGE_ID}/photos`, { url: String(card.image_url), message: String(card.caption), published: "true" }, token);
  if (post.kind !== "ok") {
    await worker({
      op: "release", ...ref, outcome: post.kind === "rejected" ? "failed_definitive" : "ambiguous",
      error_message: post.kind === "rejected"
        ? `Facebook rejected the post: ${post.detail}`
        : `Facebook post outcome is ambiguous (${post.detail}). Check the Page before retrying.`,
    });
    return { slot_id: slotId, status: post.kind, detail: post.detail };
  }
  const postId = String(post.data.post_id ?? post.data.id);
  const rec = await worker({ op: "record_post", ...ref, facebook_post_id: postId });
  if (!rec.ok) {
    await worker({ op: "release", ...ref, outcome: "ambiguous", error_message: "Facebook post ID could not be recorded; check the Page before retrying." });
    return { slot_id: slotId, status: "ambiguous_record_failed", facebook_post_id: postId };
  }
  const fin = await worker({ op: "confirm", ...ref, slot_id: slotId, facebook_post_id: postId });
  return { slot_id: slotId, status: "published", facebook_post_id: postId, confirmed: fin.ok };
}

async function runComments(token: string, max: number) {
  const out: unknown[] = [];
  for (let i = 0; i < max; i++) {
    const claim = await worker({ op: "claim_comment" });
    const c = claim.data as Record<string, unknown>;
    if (!claim.ok || c.status !== "claimed") break;
    const r = await graphPost(`${String(c.facebook_post_id)}/comments`, { message: String(c.comment_text) }, token);
    if (r.kind === "ok") {
      await worker({ op: "finish_comment", job_id: c.job_id, facebook_comment_id: String(r.data.id) });
      out.push({ job_id: c.job_id, status: "posted" });
    } else {
      await worker({ op: "finish_comment", job_id: c.job_id, error_message: `Facebook comment failed (${r.kind}); retry scheduled by the worker. ${r.detail}`.slice(0, 900) });
      out.push({ job_id: c.job_id, status: r.kind });
    }
  }
  return out;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const url = Deno.env.get("SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return json({ error: "server_configuration_missing" }, 503);
  const supabase = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: authorized, error: authErr } = await supabase.rpc("dawah_hadith_cron_authorized", { p_token: req.headers.get("x-dawah-cron-token") ?? "" });
  if (authErr || authorized !== true) return json({ error: "unauthorized" }, 401);

  const token = Deno.env.get("FB_PAGE_ACCESS_TOKEN") ?? "";
  if (token.length < 40) return json({ error: "fb_token_not_configured", note: "Nothing was claimed." }, 503);

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { /* empty */ }
  try {
    if (body.kind === "comments") return json({ comments: await runComments(token, Math.min(Number(body.max ?? 5), 10)) });
    const slotId = String(body.slot_id ?? "");
    if (!SLOTS.has(slotId)) return json({ error: "invalid_slot_id" }, 400);
    return json(await publishSlot(slotId, token));
  } catch (e) {
    return json({ error: "direct_publish_failed", detail: String(e).slice(0, 300) }, 500);
  }
});
