import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";
import {
  matchesVerifiedAfricaTransaction,
  parseAfricaWebhook,
  verifyAfricaWebhookSignature,
} from "./verification.ts";

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
});
async function readBody(req: Request, max = 16384) {
  const reader = req.body?.getReader();
  if (!reader) return "";
  const chunks: Uint8Array[] = []; let total = 0;
  while (true) {
    const item = await reader.read(); if (item.done) break;
    total += item.value.byteLength;
    if (total > max) { await reader.cancel(); throw new RangeError("Request is too large."); }
    chunks.push(item.value);
  }
  const bytes = new Uint8Array(total); let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  return new TextDecoder().decode(bytes);
}
Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  const webhookSecret = Deno.env.get("OBPAY_WEBHOOK_SECRET");
  const obpaySecret = Deno.env.get("OBPAY_SECRET_KEY");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!webhookSecret || !obpaySecret || !supabaseUrl || !serviceKey) return json({ error: "Webhook service is not configured." }, 503);
  let raw: string;
  try { raw = await readBody(req); }
  catch (e) { return json({ error: e instanceof RangeError ? e.message : "Invalid request body." }, e instanceof RangeError ? 413 : 400); }
  if (!await verifyAfricaWebhookSignature(raw, req.headers.get("X-ObPay-Signature") || "", webhookSecret)) {
    return json({ error: "Invalid webhook signature." }, 401);
  }
  const parsed = parseAfricaWebhook(raw);
  if (parsed.kind === "invalid") return json({ error: "Invalid webhook body or collection fields." }, 400);
  if (parsed.kind === "ping") return json({ received: true, ignored: true });
  if (parsed.kind === "unsupported") return json({ error: "Unsupported event." }, 400);
  const event = parsed.event;
  const controller = new AbortController(); const timeout = setTimeout(() => controller.abort(), 8000);
  let lookup: Response, body: any;
  try {
    lookup = await fetch("https://obpay.online/api/public/v1/transactions/" + encodeURIComponent(event.reference), {
      headers: { Authorization: "Bearer " + obpaySecret, Accept: "application/json" }, signal: controller.signal,
    });
    body = await lookup.json().catch(() => ({}));
  } catch {
    return json({ error: "ObPay transaction verification is temporarily unavailable." }, 503);
  } finally { clearTimeout(timeout); }
  const candidate = body?.data;
  if (!lookup.ok || body?.success !== true || !matchesVerifiedAfricaTransaction(candidate, event)) {
    return json({ error: "ObPay transaction does not match the signed webhook." }, 409);
  }
  const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const processed = await admin.rpc("process_obpay_africa_activation_status", {
    p_reference: event.reference, p_status: event.status,
    p_amount: Number(candidate.amount), p_currency: String(candidate.currency),
  });
  if (processed.error) {
    console.error("Africa activation webhook processing failed:", processed.error.message);
    return json({ error: "Payment notification could not be processed." }, 503);
  }
  return json({ received: true, result: processed.data });
});
