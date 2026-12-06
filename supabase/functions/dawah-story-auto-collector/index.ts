import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.0";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const COLLECTOR_SECRET = Deno.env.get("STORY_COLLECTOR_SECRET") ?? "";
const MAX_FEED_BYTES = 1_500_000;
const MAX_ITEMS_PER_SOURCE = 20;
const ALLOWED_RIGHTS = new Set(["public_domain", "cc_by", "cc_by_sa", "permission_granted"]);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

function constantTimeEqual(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function safeFeedUrl(raw: string): URL {
  const url = new URL(raw);
  if (url.protocol !== "https:" || url.username || url.password || url.port && url.port !== "443") {
    throw new Error("Only public HTTPS feed URLs on the standard port are allowed.");
  }
  const host = url.hostname.toLowerCase();
  if (host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") ||
      /^\d{1,3}(\.\d{1,3}){3}$/.test(host) || host.includes(":")) {
    throw new Error("Private, local, and literal-IP feed hosts are not allowed.");
  }
  return url;
}

function decodeXml(value: string): string {
  return value
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([\da-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16)))
    .replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'");
}

function stripMarkup(value: string): string {
  return decodeXml(value.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "")
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, "")
    .replace(/<[^>]+>/g, " ").replace(/\s+/g, " ")).trim();
}

function tag(block: string, names: string[]): string {
  for (const name of names) {
    const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const m = block.match(new RegExp("<(?:" + escaped + ")(?:\\s[^>]*)?>([\\s\\S]*?)<\\/" + escaped + "\\s*>", "i"));
    if (m?.[1]) return m[1].trim();
  }
  return "";
}

function parseFeed(xml: string): Array<{ id: string; title: string; url: string; author: string; content: string }> {
  const atom = /<entry\b[\s\S]*?<\/entry>/gi;
  const rss = /<item\b[\s\S]*?<\/item>/gi;
  const blocks = [...(xml.match(/<entry\b[\s\S]*?<\/entry>/gi) ?? []), ...(xml.match(/<item\b[\s\S]*?<\/item>/gi) ?? [])].slice(0, MAX_ITEMS_PER_SOURCE);
  return blocks.map((b, i) => {
    const linkTag = b.match(/<link\b([^>]*)\/?\s*>/i);
    const href = linkTag?.[1]?.match(/\bhref=["']([^"']+)["']/i)?.[1];
    const linkText = tag(b, ["link"]);
    const url = href || decodeXml(linkText.replace(/<[^>]*>/g, "").trim());
    const title = stripMarkup(tag(b, ["title"])) || "Untitled feed item";
    const content = tag(b, ["content:encoded", "content", "description", "summary"]);
    const id = stripMarkup(tag(b, ["guid", "id"])) || url || title + ":" + i;
    const author = stripMarkup(tag(b, ["author", "dc:creator", "name"]));
    return { id, title, url, author, content };
  }).filter(x => x.url && /^https:\/\//i.test(x.url));
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(x => x.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST required" }, 405);
  if (!SUPABASE_URL || !SERVICE_ROLE_KEY || !COLLECTOR_SECRET) return json({ error: "Collector is not configured." }, 503);
  if (!constantTimeEqual(req.headers.get("x-story-collector-secret") ?? "", COLLECTOR_SECRET)) return json({ error: "Unauthorized" }, 401);

  const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });
  const { data: sources, error: sourceError } = await supabase
    .from("dawah_story_sources").select("*").eq("enabled", true).not("feed_url", "is", null).limit(10);
  if (sourceError) return json({ error: "Could not load source registry." }, 500);

  const report: Array<Record<string, unknown>> = [];
  for (const source of sources ?? []) {
    try {
      const feedUrl = safeFeedUrl(source.feed_url);
      const response = await fetch(feedUrl, { headers: { "accept": "application/atom+xml, application/rss+xml, application/xml, text/xml" }, redirect: "error", signal: AbortSignal.timeout(12_000) });
      if (!response.ok) throw new Error("Feed returned HTTP " + response.status);
      const body = await response.text();
      if (new TextEncoder().encode(body).length > MAX_FEED_BYTES) throw new Error("Feed exceeded size limit.");
      const items = parseFeed(body);
      let inserted = 0;
      for (const item of items) {
        const plain = stripMarkup(item.content);
        const rightsVerified = source.rights_verified === true && ALLOWED_RIGHTS.has(source.rights_basis) && Boolean(source.rights_evidence?.trim());
        const excerpt = plain ? plain.slice(0, 400) : null;
        const fullText = rightsVerified && plain.length > 400 ? plain : rightsVerified ? plain : null;
        const digest = plain ? await sha256(plain) : null;
        const row = {
          source_id: source.id,
          source_item_id: item.id,
          source_url: item.url,
          title: item.title,
          author_name: item.author || source.author_name || null,
          book_title: source.book_title || null,
          excerpt,
          full_text: fullText,
          rights_basis: source.rights_basis || "unknown",
          rights_verified: rightsVerified,
          content_sha256: digest,
          review_status: rightsVerified ? "pending_editor_review" : "pending_rights_review",
        };
        const { error } = await supabase.from("dawah_story_candidates").upsert(row, { onConflict: "source_id,source_item_id", ignoreDuplicates: true });
        if (error) throw new Error("Candidate insert failed: " + error.message);
        inserted++;
      }
      await supabase.from("dawah_story_sources").update({ last_collected_at: new Date().toISOString(), last_error: null }).eq("id", source.id);
      report.push({ source_id: source.id, fetched: items.length, inserted_or_seen: inserted, rights_verified: source.rights_verified === true });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Unknown collector error";
      await supabase.from("dawah_story_sources").update({ last_error: message }).eq("id", source.id);
      report.push({ source_id: source.id, error: message });
    }
  }
  return json({ ok: true, sources_processed: report.length, report, publication_performed: false });
});
