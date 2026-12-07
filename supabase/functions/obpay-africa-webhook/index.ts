import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
});
function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}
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
async function verifySignature(raw: string, signature: string, secret: string) {
  if (!/^[0-9a-f]{64}$/i.test(signature) || !secret) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const expected = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw)));
  const supplied = new Uint8Array(signature.match(/.{2}/g)!.map(x => parseInt(x, 16)));
  if (supplied.length !== expected.length) return false;
  let diff = 0; for (let i = 0; i < expected.length; i++) diff |= expected[i] ^ supplied[i];
  return diff === 0;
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
  if (!await verifySignature(raw, req.headers.get("X-ObPay-Signature") || "", webhookSecret)) {
    return json({ error: "Invalid webhook signature." }, 401);
  }
  let payload: any;
  try { payload = JSON.parse(raw); } catch { return json({ error: "Invalid webhook body." }, 400); }
  if (!isRecord(payload) || typeof payload.event !== "string") return json({ error: "Invalid webhook event." }, 400);
  if (payload.event === "test.ping") return json({ received: true, ignored: true });
  if (!["collection.success", "collection.failed"].includes(payload.event)) return json({ error: "Unsupported event." }, 400);
  const data = payload.data;
  const status = payload.event.endsWith(".success") ? "success" : "failed";
  if (!isRecord(data) || typeof data.reference !== "string" ||
      !data.reference.toUpperCase().startsWith("AF-OBP-") ||
      data.type !== "collection" || data.status !== status ||
      typeof data.amount !== "number" || data.amount <= 0 || typeof data.currency !== "string") {
    return json({ error: "Required Africa collection fields are invalid." }, 400);
  }
  const controller = new AbortController(); const timeout = setTimeout(() => controller.abort(), 8000);
  let lookup: Response, body: any;
  try {
    lookup = await fetch("https://obpay.online/api/public/v1/transactions/" + encodeURIComponent(data.reference), {
      headers: { Authorization: "Bearer " + obpaySecret, Accept: "application/json" }, signal: controller.signal,
    });
    body = await lookup.json().catch(() => ({}));
  } catch {
    return json({ error: "ObPay transaction verification is temporarily unavailable." }, 503);
  } finally { clearTimeout(timeout); }
  const candidate = body?.data;
  if (!lookup.ok || body?.success !== true || !isRecord(candidate) ||
      candidate.reference !== data.reference || candidate.type !== "collection" ||
      String(candidate.status || "").toLowerCase() !== status ||
      Number(candidate.amount) !== data.amount ||
      String(candidate.currency || "").toUpperCase() !== data.currency.toUpperCase()) {
    return json({ error: "ObPay transaction does not match the signed webhook." }, 409);
  }
  const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const processed = await admin.rpc("process_obpay_africa_activation_status", {
    p_reference: data.reference, p_status: status,
    p_amount: Number(candidate.amount), p_currency: String(candidate.currency),
  });
  if (processed.error) {
    console.error("Africa activation webhook processing failed:", processed.error.message);
    return json({ error: "Payment notification could not be processed." }, 503);
  }
  return json({ received: true, result: processed.data });
});
