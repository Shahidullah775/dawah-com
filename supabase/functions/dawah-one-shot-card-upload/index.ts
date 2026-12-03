import "jsr:@supabase/functions-js/edge-runtime.d.ts";
Deno.serve((_req: Request) => new Response(
  JSON.stringify({ error: "endpoint_disabled", message: "This temporary upload endpoint has been disabled." }),
  { status: 410, headers: { "content-type": "application/json" } }
));