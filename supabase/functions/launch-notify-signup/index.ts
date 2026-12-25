import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const SITE_ORIGINS = new Set([
  "https://payruxa.com",
  "https://www.payruxa.com",
  "https://world-inc-dev.github.io",
  "http://localhost:8000",
  "http://127.0.0.1:8000",
]);
const recentRequests = new Map<string, { count: number; resetAt: number }>();

function respond(req: Request, payload: Record<string, unknown>, status = 200) {
  const origin = req.headers.get("origin") || "";
  const headers = new Headers({
    "Content-Type": "application/json",
    "Cache-Control": "no-store",
    "Vary": "Origin",
  });
  if (SITE_ORIGINS.has(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
    headers.set("Access-Control-Allow-Headers", "authorization, x-client-info, apikey, content-type");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  }
  return new Response(JSON.stringify(payload), { status, headers });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return respond(req, { ok: true });
  if (req.method !== "POST") return respond(req, { error: "Method not allowed." }, 405);

  const origin = req.headers.get("origin") || "";
  if (origin && !SITE_ORIGINS.has(origin)) return respond(req, { error: "Origin not allowed." }, 403);

  const ip = req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
  const now = Date.now();
  const bucket = recentRequests.get(ip);
  if (bucket && bucket.resetAt > now && bucket.count >= 8) {
    return respond(req, { error: "Too many attempts. Please try again shortly." }, 429);
  }
  if (!bucket || bucket.resetAt <= now) recentRequests.set(ip, { count: 1, resetAt: now + 60_000 });
  else bucket.count += 1;

  let body: { email?: unknown; consent?: unknown; website?: unknown };
  try {
    body = await req.json();
  } catch {
    return respond(req, { error: "Please enter a valid email address." }, 400);
  }

  if (typeof body.website === "string" && body.website.trim()) {
    return respond(req, { ok: true, message: "Thanks. You're on the list." });
  }
  if (body.consent !== true) {
    return respond(req, { error: "Please confirm that you want a launch-day email." }, 400);
  }
  if (typeof body.email !== "string") {
    return respond(req, { error: "Please enter a valid email address." }, 400);
  }

  const email = body.email.trim().toLowerCase();
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) {
    return respond(req, { error: "Please enter a valid email address." }, 400);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceKey) {
    return respond(req, { error: "Notifications are temporarily unavailable. Please try again later." }, 503);
  }

  const headers = {
    apikey: serviceKey,
    Authorization: `Bearer ${serviceKey}`,
    "Content-Type": "application/json",
  };

  try {
    const configRes = await fetch(
      `${supabaseUrl}/rest/v1/launch_notification_config?select=launch_at,launch_activated&singleton=eq.true&limit=1`,
      { headers },
    );
    if (!configRes.ok) {
      console.error("Launch config lookup failed:", configRes.status, await configRes.text());
      return respond(req, { error: "Notifications are temporarily unavailable. Please try again later." }, 503);
    }
    const configs = await configRes.json();
    const config = configs?.[0];
    if (!config) return respond(req, { error: "Launch notifications are not configured yet." }, 503);

    if (config.launch_activated && config.launch_at && Date.now() >= new Date(config.launch_at).getTime()) {
      return respond(req, { error: "Payruxa has officially launched. The launch notification list is now closed." }, 410);
    }

    const insert = await fetch(`${supabaseUrl}/rest/v1/launch_notification_subscribers`, {
      method: "POST",
      headers: { ...headers, Prefer: "return=minimal" },
      body: JSON.stringify({
        email,
        consent_at: new Date().toISOString(),
        source: "payruxa_launch_countdown",
      }),
    });

    if (insert.status === 409) {
      return respond(req, {
        ok: true,
        alreadySubscribed: true,
        message: "You're already on the launch notification list.",
      });
    }
    if (!insert.ok) {
      console.error("Launch signup insert failed:", insert.status, await insert.text());
      return respond(req, { error: "We couldn't save your email just now. Please try again." }, 502);
    }

    return respond(req, {
      ok: true,
      message: "You're on the list. We'll email you when Payruxa launches.",
    }, 201);
  } catch (error) {
    console.error("Launch signup error:", error);
    return respond(req, { error: "Connection issue. Please try again." }, 502);
  }
});
