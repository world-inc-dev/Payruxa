import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const BATCH_SIZE = 100;
const PAYRUXA_URL = "https://world-inc-dev.github.io/Payruxa/";

function json(payload: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceKey) return json({ error: "Server configuration is incomplete." }, 503);

  const headers = {
    apikey: serviceKey,
    Authorization: `Bearer ${serviceKey}`,
    "Content-Type": "application/json",
  };

  const configRes = await fetch(
    `${supabaseUrl}/rest/v1/launch_notification_config?select=dispatch_key,launch_at,launch_activated&singleton=eq.true&limit=1`,
    { headers },
  );
  if (!configRes.ok) return json({ error: "Dispatch configuration unavailable." }, 503);
  const configs = await configRes.json();
  const config = configs?.[0];
  const expectedKey = config?.dispatch_key;

  if (!expectedKey || req.headers.get("x-launch-dispatch-key") !== expectedKey) {
    return json({ error: "Unauthorized." }, 401);
  }

  // The dispatcher stays dormant until the owner explicitly activates a launch timestamp.
  if (!config.launch_activated || !config.launch_at) {
    return json({ ok: true, waitingForLaunchActivation: true, sent: 0 });
  }
  if (Date.now() < new Date(config.launch_at).getTime()) {
    return json({ ok: true, waitingForLaunch: true, sent: 0 });
  }

  const pendingRes = await fetch(
    `${supabaseUrl}/rest/v1/launch_notification_subscribers?select=id,email&notification_sent_at=is.null&order=created_at.asc&limit=${BATCH_SIZE}`,
    { headers },
  );
  if (!pendingRes.ok) return json({ error: "Could not load pending launch notifications." }, 502);
  const pending = await pendingRes.json();

  if (!Array.isArray(pending) || pending.length === 0) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/stop_launch_notification_retries`, {
      method: "POST", headers, body: "{}",
    });
    return json({ ok: true, sent: 0, complete: true });
  }

  const resendKey = Deno.env.get("RESEND_API_KEY");
  const fromEmail = Deno.env.get("PAYRUXA_FROM_EMAIL");
  if (!resendKey || !fromEmail) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/start_launch_notification_retries`, {
      method: "POST", headers, body: "{}",
    });
    return json({ error: "Email delivery is not configured. Add RESEND_API_KEY and PAYRUXA_FROM_EMAIL in Supabase Function Secrets." }, 503);
  }

  const emails = pending.map((subscriber: { email: string }) => ({
    from: fromEmail,
    to: [subscriber.email],
    subject: "Payruxa is officially live",
    html: `<!doctype html><html><body style="margin:0;background:#071b49;font-family:Arial,sans-serif;color:#f7f9ff"><div style="max-width:600px;margin:36px auto;padding:38px 26px;background:#0b2458;border:1px solid #294477;border-radius:22px"><div style="width:54px;height:54px;border-radius:16px;background:linear-gradient(135deg,#ff3d91,#477be7);color:#fff;font-size:25px;font-weight:900;text-align:center;line-height:54px">P</div><p style="margin:22px 0 8px;color:#ff9fc9;font-size:12px;font-weight:bold;letter-spacing:2px;text-transform:uppercase">The wait is over</p><h1 style="margin:0 0 14px;font-size:32px;line-height:1.15;color:#fff">Payruxa is now live.</h1><p style="font-size:16px;line-height:1.7;color:#c5d2ee">The official launch has arrived. You can now visit Payruxa, create your account and get started.</p><a href="${PAYRUXA_URL}" style="display:inline-block;margin-top:14px;padding:14px 22px;border-radius:12px;background:linear-gradient(100deg,#ff3d91,#477be7);color:#fff;text-decoration:none;font-weight:bold">Create your Payruxa account</a><p style="margin-top:30px;color:#9eafd2;font-size:12px;line-height:1.6">You received this one-time announcement because you asked Payruxa to notify you on launch day.</p><p style="margin-top:22px;color:#fff;font-size:11px;font-weight:bold;letter-spacing:2px">LIFETECH MANAGEMENT</p></div></body></html>`,
    text: `Payruxa is now live. Create your account at ${PAYRUXA_URL} . You received this one-time announcement because you asked Payruxa to notify you on launch day. — LIFETECH MANAGEMENT`,
  }));

  const ids = pending.map((subscriber: { id: string }) => subscriber.id);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(ids.join(",")));
  const idempotencyHash = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  const sendRes = await fetch("https://api.resend.com/emails/batch", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${resendKey}`,
      "Content-Type": "application/json",
      "Idempotency-Key": `payruxa-launch-${idempotencyHash}`,
    },
    body: JSON.stringify(emails),
  });

  if (!sendRes.ok) {
    const errorText = (await sendRes.text()).slice(0, 500);
    await fetch(`${supabaseUrl}/rest/v1/launch_notification_subscribers?id=in.(${ids.join(",")})`, {
      method: "PATCH",
      headers: { ...headers, Prefer: "return=minimal" },
      body: JSON.stringify({
        notification_attempts: 1,
        last_notification_error: errorText,
      }),
    });
    await fetch(`${supabaseUrl}/rest/v1/rpc/start_launch_notification_retries`, {
      method: "POST", headers, body: "{}",
    });
    return json({ error: "Email provider rejected the batch. It will be retried." }, 502);
  }

  const markRes = await fetch(`${supabaseUrl}/rest/v1/launch_notification_subscribers?id=in.(${ids.join(",")})`, {
    method: "PATCH",
    headers: { ...headers, Prefer: "return=minimal" },
    body: JSON.stringify({
      notification_sent_at: new Date().toISOString(),
      last_notification_error: null,
    }),
  });

  if (!markRes.ok) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/start_launch_notification_retries`, {
      method: "POST", headers, body: "{}",
    });
    return json({ error: "Delivery records could not be updated. Review email provider logs." }, 502);
  }

  const moreRes = await fetch(
    `${supabaseUrl}/rest/v1/launch_notification_subscribers?select=id&notification_sent_at=is.null&limit=1`,
    { headers },
  );
  const more = moreRes.ok ? await moreRes.json() : [{ id: "unknown" }];
  if (Array.isArray(more) && more.length > 0) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/start_launch_notification_retries`, {
      method: "POST", headers, body: "{}",
    });
  } else {
    await fetch(`${supabaseUrl}/rest/v1/rpc/stop_launch_notification_retries`, {
      method: "POST", headers, body: "{}",
    });
  }

  return json({ ok: true, sent: pending.length, remaining: Array.isArray(more) ? more.length > 0 : true });
});
