import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";
import {
  matchesConfiguredTransaction,
  parseGlobalWebhook,
  readGlobalWebhookReference,
  verifyWebhookSignature,
} from "../activation-international-checkout/payment.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });

async function readBody(req: Request, maximum = 16384) {
  const declaredLength = Number(req.headers.get("content-length") || 0);
  if (declaredLength > maximum) throw new RangeError("Request is too large.");
  const reader = req.body?.getReader();
  if (!reader) return "";
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const item = await reader.read();
    if (item.done) break;
    total += item.value.byteLength;
    if (total > maximum) {
      await reader.cancel();
      throw new RangeError("Request is too large.");
    }
    chunks.push(item.value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  const webhookSecret = Deno.env.get("OBPAY_WEBHOOK_SECRET");
  const obpaySecret = Deno.env.get("OBPAY_SECRET_KEY");
  const serviceUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!webhookSecret || !obpaySecret || !serviceUrl || !serviceKey) {
    return json({ error: "Payment webhook service is not configured." }, 503);
  }

  let rawBody: string;
  try {
    rawBody = await readBody(req);
  } catch (error) {
    return json(
      {
        error: error instanceof RangeError
          ? error.message
          : "Invalid webhook body.",
      },
      error instanceof RangeError ? 413 : 400,
    );
  }
  const signature = req.headers.get("X-ObPay-Signature") || "";
  if (!await verifyWebhookSignature(rawBody, signature, webhookSecret)) {
    return json({ error: "Invalid webhook signature." }, 401);
  }
  const initial = parseGlobalWebhook(rawBody, []);
  if (initial.kind === "ping") return json({ received: true, ignored: true });
  if (initial.kind === "invalid") {
    return json({ error: "Invalid payment webhook fields." }, 400);
  }
  const reference = readGlobalWebhookReference(rawBody);
  if (!reference) {
    return json({ error: "A valid payment reference is required." }, 400);
  }

  const admin = createClient(serviceUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: attempt, error: attemptError } = await admin.from(
    "activation_payment_attempts",
  )
    .select(
      "id,transaction_reference,expected_amount,currency,payment_method,country_group,provider_route_id,status",
    )
    .eq("transaction_reference", reference)
    .eq("country_group", "international")
    .maybeSingle();
  if (attemptError) {
    console.error(
      "International webhook attempt lookup failed:",
      attemptError.message,
    );
    return json({ error: "Payment attempt could not be verified." }, 503);
  }
  if (!attempt || !attempt.provider_route_id) {
    return json({ received: true, ignored: true });
  }

  const { data: route, error: routeError } = await admin.from(
    "activation_global_payment_routes",
  )
    .select("provider_code").eq("id", attempt.provider_route_id).maybeSingle();
  if (routeError || !route) {
    return json({ error: "Payment route could not be verified." }, 503);
  }
  const { data: provider, error: providerError } = await admin.from(
    "activation_global_payment_providers",
  )
    .select("provider_code,adapter,webhook_secret_name,webhook_event_names")
    .eq("provider_code", route.provider_code).maybeSingle();
  if (
    providerError || !provider || provider.adapter !== "obpay" ||
    provider.webhook_secret_name !== "OBPAY_WEBHOOK_SECRET"
  ) {
    return json({
      error: "Payment provider webhook configuration is unavailable.",
    }, 503);
  }
  const allowedEvents = Array.isArray(provider.webhook_event_names)
    ? provider.webhook_event_names.filter((event: unknown) =>
      typeof event === "string"
    )
    : [];
  const parsed = parseGlobalWebhook(rawBody, allowedEvents);
  if (parsed.kind === "unsupported") {
    return json(
      { error: "Webhook event is not configured for this provider." },
      400,
    );
  }
  if (parsed.kind !== "collection") {
    return json({ error: "Invalid payment webhook fields." }, 400);
  }

  const paymentMethod = attempt.payment_method;
  if (
    parsed.payment.reference !== attempt.transaction_reference ||
    parsed.payment.paymentMethod !== paymentMethod
  ) {
    return json({ error: "Webhook does not match the payment attempt." }, 409);
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8000);
  let lookup: Response;
  let lookupBody: any;
  try {
    lookup = await fetch(
      "https://obpay.online/api/public/v1/transactions/" +
        encodeURIComponent(attempt.transaction_reference),
      {
        headers: {
          Authorization: "Bearer " + obpaySecret,
          Accept: "application/json",
        },
        signal: controller.signal,
      },
    );
    lookupBody = await lookup.json().catch(() => ({}));
  } catch {
    return json({
      error: "Provider transaction verification is temporarily unavailable.",
    }, 503);
  } finally {
    clearTimeout(timeout);
  }

  const verified = matchesConfiguredTransaction(lookupBody?.data, {
    reference: attempt.transaction_reference,
    amount: Number(attempt.expected_amount),
    currency: attempt.currency,
    paymentMethod,
  });
  if (
    !lookup.ok || lookupBody?.success !== true || !verified ||
    verified.status !== parsed.payment.status ||
    verified.amount !== parsed.payment.amount ||
    verified.currency !== parsed.payment.currency ||
    verified.paymentMethod !== parsed.payment.paymentMethod
  ) {
    return json({
      error: "Provider transaction does not match the signed webhook.",
    }, 409);
  }

  const processed = await admin.rpc("process_configured_activation_status", {
    p_reference: attempt.transaction_reference,
    p_status: verified.status,
    p_amount: verified.amount,
    p_currency: verified.currency,
    p_provider_transaction_id: verified.transactionId,
    p_verification_source: "signed_webhook",
  });
  if (processed.error) {
    console.error(
      "International webhook payment processing failed:",
      processed.error.message,
    );
    return json({ error: "Verified payment could not be processed yet." }, 503);
  }
  return json({ received: true, result: processed.data });
});
