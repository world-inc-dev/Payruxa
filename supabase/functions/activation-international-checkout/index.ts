import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";
import {
  type GlobalPaymentMethod,
  isSecureHostedCheckoutUrl,
  isUuid,
  matchesConfiguredTransaction,
  normalizeProviderStatus,
} from "./payment.ts";

type Admin = ReturnType<typeof createClient<any>>;

const cors = {
  "Access-Control-Allow-Origin": "https://world-inc-dev.github.io",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      ...cors,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });
const providerApi = "https://obpay.online/api/public/v1";
const frontendUrl = "https://world-inc-dev.github.io/Payruxa/";

function isLiveCountry(country: any) {
  return country?.enabled === true &&
    typeof country.merchant_approval_reference === "string" &&
    country.merchant_approval_reference.trim().length > 0 &&
    typeof country.merchant_approved_at === "string";
}

function isLiveRoute(route: any) {
  return route?.enabled === true && route?.merchant_approved === true &&
    typeof route.merchant_approval_reference === "string" &&
    route.merchant_approval_reference.trim().length > 0 &&
    typeof route.merchant_approved_at === "string" &&
    route?.live_tested === true &&
    typeof route.live_test_reference === "string" &&
    route.live_test_reference.trim().length > 0 &&
    typeof route.live_tested_at === "string" &&
    typeof route.live_tested_by === "string";
}

async function fxToUgx(
  currency: string,
): Promise<{ rate: number; asOf: string }> {
  if (currency === "UGX") return { rate: 1, asOf: new Date().toISOString() };
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8000);
  try {
    const response = await fetch(
      "https://open.er-api.com/v6/latest/" + encodeURIComponent(currency),
      { headers: { Accept: "application/json" }, signal: controller.signal },
    );
    if (!response.ok) {
      throw new Error("The current exchange rate is unavailable.");
    }
    const result = await response.json();
    const rate = Number(result?.rates?.UGX);
    const updated = Number(result?.time_last_update_unix);
    const asOf = new Date(updated * 1000);
    if (
      result?.result !== "success" || result?.base_code !== currency ||
      !Number.isFinite(rate) || rate <= 0 || !Number.isFinite(updated) ||
      asOf.getTime() < Date.now() - 48 * 60 * 60 * 1000 ||
      asOf.getTime() > Date.now() + 5 * 60 * 1000
    ) {
      throw new Error("The current exchange rate is stale or invalid.");
    }
    return { rate, asOf: asOf.toISOString() };
  } finally {
    clearTimeout(timeout);
  }
}

async function readJsonBody(req: Request, maximum = 8192): Promise<any> {
  const declaredLength = Number(req.headers.get("content-length") || 0);
  if (declaredLength > maximum) throw new RangeError("Request is too large.");
  const reader = req.body?.getReader();
  if (!reader) throw new SyntaxError("Invalid request body.");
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
  const raw = new TextDecoder().decode(bytes);
  try {
    return JSON.parse(raw);
  } catch {
    throw new SyntaxError("Invalid request body.");
  }
}

async function rateLimit(admin: Admin, callerId: string, serviceKey: string) {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(
      "activation-international-checkout:" + callerId + ":" + serviceKey,
    ),
  );
  const keyHash = Array.from(
    new Uint8Array(digest),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  return await admin.rpc("consume_edge_rate_limit", {
    p_key_hash: keyHash,
    p_limit: 25,
    p_window_seconds: 900,
  });
}

async function getProvider(
  admin: Admin,
  providerCode: string,
  requireEnabled = true,
) {
  const { data, error } = await admin.from(
    "activation_global_payment_providers",
  )
    .select(
      "provider_code,display_name,adapter,enabled,secret_name,webhook_secret_name,mobile_network_parameter,checkout_hosts,webhook_event_names",
    )
    .eq("provider_code", providerCode).maybeSingle();
  if (error) {
    throw new Error("Payment provider configuration could not be loaded.");
  }
  if (
    !data || (requireEnabled && data.enabled !== true) ||
    data.adapter !== "obpay" ||
    data.secret_name !== "OBPAY_SECRET_KEY"
  ) {
    throw new Error("This payment provider is not available.");
  }
  return data;
}

async function getLiveRoute(
  admin: Admin,
  routeId: string,
  countryCode: string,
  currency: string,
  method: GlobalPaymentMethod,
) {
  if (!isUuid(routeId)) throw new Error("Choose an available payment route.");
  const { data: route, error: routeError } = await admin.from(
    "activation_global_payment_routes",
  )
    .select(
      "id,country_code,currency,provider_code,payment_method,display_name,network_code,provider_network_code,hosted_checkout,enabled,merchant_approved,merchant_approval_reference,merchant_approved_at,live_tested,live_test_reference,live_tested_at,live_tested_by",
    )
    .eq("id", routeId)
    .eq("country_code", countryCode)
    .eq("currency", currency)
    .eq("payment_method", method)
    .maybeSingle();
  if (routeError) {
    throw new Error("Payment route configuration could not be loaded.");
  }
  if (!route || !isLiveRoute(route)) {
    throw new Error("This payment route is not approved and tested.");
  }

  const { data: country, error: countryError } = await admin.from(
    "activation_global_country_settings",
  )
    .select(
      "country_code,currency,country_name,is_default,enabled,merchant_approval_reference,merchant_approved_at",
    )
    .eq("country_code", countryCode).eq("currency", currency).eq(
      "is_default",
      true,
    ).maybeSingle();
  if (countryError) {
    throw new Error("Country payment configuration could not be loaded.");
  }
  if (!isLiveCountry(country)) {
    throw new Error("This country and currency are not approved for payment.");
  }

  const provider = await getProvider(admin, route.provider_code);
  if (
    !Array.isArray(provider.webhook_event_names) ||
    provider.webhook_event_names.length === 0
  ) {
    throw new Error("The provider webhook event contract is not configured.");
  }
  if (
    method === "card" &&
    (route.hosted_checkout !== true ||
      !Array.isArray(provider.checkout_hosts) ||
      provider.checkout_hosts.length === 0)
  ) {
    throw new Error(
      "Secure hosted card checkout is not configured for this route.",
    );
  }
  if (
    method === "mobile_money" &&
    (!route.network_code || !route.provider_network_code ||
      !provider.mobile_network_parameter)
  ) {
    throw new Error(
      "The supported mobile-money network mapping is incomplete.",
    );
  }
  return { route, country, provider };
}

async function callAfrica(
  body: any,
  serviceUrl: string,
  serviceKey: string,
  token: string,
) {
  const response = await fetch(
    serviceUrl.replace(/\/+$/, "") + "/functions/v1/obpay-africa-activation",
    {
      method: "POST",
      headers: {
        Authorization: "Bearer " + token,
        apikey: serviceKey,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify(body),
    },
  );
  const result = await response.json().catch(() => ({}));
  return { result, status: response.status };
}

async function proxyAfrica(
  body: any,
  serviceUrl: string,
  serviceKey: string,
  token: string,
) {
  const { result, status } = await callAfrica(
    body,
    serviceUrl,
    serviceKey,
    token,
  );
  return json({ ...result, checkout_mode: "africa" }, status);
}

async function getAfricaOptionsWithCard(
  admin: Admin,
  countryCode: string,
  serviceUrl: string,
  serviceKey: string,
  token: string,
) {
  const { result: africaOptions, status } = await callAfrica(
    { action: "get_options" },
    serviceUrl,
    serviceKey,
    token,
  );
  if (status !== 200 || !Array.isArray(africaOptions?.packages)) {
    return json({ ...africaOptions, checkout_mode: "africa" }, status);
  }

  const globalResponse = await listGlobalOptions(admin, countryCode);
  const globalOptions = await globalResponse.json().catch(() => ({}));
  if (
    globalResponse.status !== 200 ||
    !Array.isArray(globalOptions?.channels) ||
    !Array.isArray(globalOptions?.packages)
  ) {
    if (globalResponse.status >= 500) {
      console.error(
        "Configured card options could not be loaded for Africa country:",
        countryCode,
      );
    }
    return json({ ...africaOptions, checkout_mode: "africa" }, status);
  }
  const africaPackage = africaOptions.packages.find(
    (item: any) => item.package_code === "activation",
  );
  const globalPackage = globalOptions.packages.find(
    (item: any) => item.package_code === "activation",
  );
  if (
    !africaPackage || !globalPackage ||
    String(africaPackage.fee_currency).toUpperCase() !==
      String(globalPackage.fee_currency).toUpperCase() ||
    Number(africaPackage.fee_amount) !== Number(globalPackage.fee_amount)
  ) {
    if (
      globalOptions.channels.some(
        (channel: any) => channel.payment_method === "card",
      )
    ) {
      console.error(
        "Configured card price does not match the Africa activation price:",
        countryCode,
      );
    }
    return json({ ...africaOptions, checkout_mode: "africa" }, status);
  }

  const cardRoutes = globalOptions.channels.filter(
    (channel: any) =>
      channel.payment_method === "card" &&
      channel.currency === africaPackage.fee_currency,
  );
  if (cardRoutes.length === 0) {
    return json({ ...africaOptions, checkout_mode: "africa" }, status);
  }
  return json({
    ...africaOptions,
    checkout_mode: "africa_global_card",
    channels: [...(africaOptions.channels || []), ...cardRoutes],
    collection_enabled: africaOptions.collection_enabled === true ||
      cardRoutes.length > 0,
    unavailable_reason: null,
  }, status);
}

async function sendActivationEmails(
  admin: Admin,
  activationId: string,
  callerId: string,
) {
  if (!isUuid(activationId)) {
    return json({ error: "A valid activation reference is required." }, 400);
  }
  const { data: activation, error } = await admin.from(
    "activation_payment_submissions",
  )
    .select("id,user_id,status,country_group").eq("id", activationId)
    .maybeSingle();
  if (error) {
    return json({
      error: "Activation notification ownership could not be verified.",
    }, 503);
  }
  if (
    !activation || activation.user_id !== callerId ||
    activation.status !== "verified" ||
    activation.country_group !== "international"
  ) {
    return json({
      error:
        "Only your verified international activation can send notifications.",
    }, 403);
  }
  const { data: queued, error: queueError } = await admin.from("email_outbox")
    .select(
      "id,recipient_email,subject,html_body,text_body,attempts,idempotency_key",
    )
    .eq("activation_submission_id", activationId).eq("status", "pending")
    .order("created_at", { ascending: true });
  if (queueError) {
    return json(
      { error: "Activation notifications could not be loaded." },
      503,
    );
  }
  const apiKey = Deno.env.get("RESEND_API_KEY");
  const sender = Deno.env.get("PAYRUXA_FROM_EMAIL");
  if (!apiKey || !sender) {
    return json({
      ok: true,
      queued: queued?.length || 0,
      setup_required: true,
    });
  }
  let sent = 0;
  for (const item of queued || []) {
    try {
      const mail = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: {
          Authorization: "Bearer " + apiKey,
          "Content-Type": "application/json",
          "Idempotency-Key": String(item.idempotency_key || item.id),
        },
        body: JSON.stringify({
          from: sender,
          to: [item.recipient_email],
          subject: item.subject,
          html: item.html_body,
          text: item.text_body,
        }),
      });
      const mailBody = await mail.json().catch(() => ({}));
      if (!mail.ok) {
        throw new Error(
          mailBody?.message || "Email provider rejected the message.",
        );
      }
      const { error: updateError } = await admin.from("email_outbox").update({
        status: "sent",
        attempts: Number(item.attempts || 0) + 1,
        sent_at: new Date().toISOString(),
        last_error: null,
      }).eq("id", item.id).eq("status", "pending");
      if (updateError) throw updateError;
      sent++;
    } catch (error) {
      const message = error instanceof Error
        ? error.message
        : "Email delivery failed.";
      const { error: updateError } = await admin.from("email_outbox").update({
        attempts: Number(item.attempts || 0) + 1,
        last_error: message.slice(0, 1000),
      }).eq("id", item.id).eq("status", "pending");
      if (updateError) {
        console.error(
          "Could not record activation email failure:",
          updateError.message,
        );
      }
      console.error("Global activation email delivery failed:", message);
    }
  }
  return json({ ok: true, sent, queued: (queued || []).length - sent });
}

async function listGlobalOptions(admin: Admin, countryCode: string) {
  const { data: country, error: countryError } = await admin.from(
    "activation_global_country_settings",
  )
    .select(
      "country_code,currency,country_name,is_default,enabled,merchant_approval_reference,merchant_approved_at",
    )
    .eq("country_code", countryCode).eq("is_default", true).maybeSingle();
  if (countryError) {
    return json(
      { error: "Country payment settings could not be loaded." },
      503,
    );
  }
  if (!country) {
    return json({
      ok: true,
      checkout_mode: "global",
      country_code: countryCode,
      packages: [],
      channels: [],
      unavailable_reason:
        "Payment methods are not configured for your country yet.",
    });
  }
  const { data: price, error: priceError } = await admin.from(
    "activation_global_activation_prices",
  )
    .select(
      "package_code,fee_amount,commission_l1_ugx,commission_l2_ugx,commission_l3_ugx",
    )
    .eq("country_code", country.country_code).eq("currency", country.currency)
    .eq("package_code", "activation").maybeSingle();
  if (priceError) {
    return json({ error: "Activation pricing could not be loaded." }, 503);
  }
  if (!price) {
    return json({
      ok: true,
      checkout_mode: "global",
      country: country.country_name,
      country_code: countryCode,
      packages: [],
      channels: [],
      unavailable_reason:
        "Activation pricing is not configured for your country.",
    });
  }
  const { data: candidates, error: routeError } = await admin.from(
    "activation_global_payment_routes",
  )
    .select(
      "id,country_code,currency,provider_code,payment_method,display_name,network_code,hosted_checkout,enabled,merchant_approved,merchant_approval_reference,merchant_approved_at,live_tested,live_test_reference,live_tested_at,live_tested_by",
    )
    .eq("country_code", country.country_code).eq("currency", country.currency)
    .eq("enabled", true).eq("merchant_approved", true).eq("live_tested", true);
  if (routeError) {
    return json({ error: "Payment routes could not be loaded." }, 503);
  }
  const routeList = isLiveCountry(country)
    ? (candidates || []).filter(isLiveRoute)
    : [];
  const providerCodes = [
    ...new Set(routeList.map((route: any) => route.provider_code)),
  ];
  const providersByCode = new Map<string, any>();
  if (providerCodes.length > 0) {
    const { data: providers, error: providerError } = await admin.from(
      "activation_global_payment_providers",
    )
      .select(
        "provider_code,display_name,adapter,enabled,mobile_network_parameter,checkout_hosts,webhook_event_names",
      )
      .in("provider_code", providerCodes).eq("enabled", true);
    if (providerError) {
      return json({ error: "Payment providers could not be loaded." }, 503);
    }
    for (const provider of providers || []) {
      if (
        provider.adapter === "obpay" &&
        Array.isArray(provider.webhook_event_names) &&
        provider.webhook_event_names.length > 0
      ) {
        providersByCode.set(provider.provider_code, provider);
      }
    }
  }
  const channels = routeList.flatMap((route: any) => {
    const provider = providersByCode.get(route.provider_code);
    if (!provider) return [];
    if (
      route.payment_method === "card" &&
      (route.hosted_checkout !== true ||
        !Array.isArray(provider.checkout_hosts) ||
        provider.checkout_hosts.length === 0)
    ) return [];
    if (
      route.payment_method === "mobile_money" &&
      (!route.network_code || !provider.mobile_network_parameter)
    ) return [];
    return [{
      provider_route_id: route.id,
      provider_code: route.provider_code,
      provider_display_name: provider.display_name,
      payment_method: route.payment_method,
      currency: route.currency,
      display_name: route.display_name,
      network_code: route.network_code,
      hosted_checkout: route.hosted_checkout,
    }];
  });
  const packages = [{
    package_code: "activation",
    fee_amount: Number(price.fee_amount),
    fee_currency: country.currency,
    commission_l1_ugx: Number(price.commission_l1_ugx),
    commission_l2_ugx: Number(price.commission_l2_ugx),
    commission_l3_ugx: Number(price.commission_l3_ugx),
  }];
  return json({
    ok: true,
    checkout_mode: "global",
    country: country.country_name,
    country_code: countryCode,
    currency: country.currency,
    collection_enabled: isLiveCountry(country) && channels.length > 0,
    packages,
    channels,
    unavailable_reason: channels.length
      ? null
      : "No approved and tested payment method is available for this country yet.",
  });
}

async function createQuote(
  admin: Admin,
  callerId: string,
  countryCode: string,
  body: any,
) {
  const method = String(body?.payment_method || "") as GlobalPaymentMethod;
  if (method !== "card" && method !== "mobile_money") {
    return json({
      error: "Choose an available Mobile Money or Bank Card route.",
    }, 400);
  }
  const routeId = String(body?.provider_route_id || "");
  const { data: country, error: countryError } = await admin.from(
    "activation_global_country_settings",
  )
    .select(
      "country_code,currency,country_name,is_default,enabled,merchant_approval_reference,merchant_approved_at",
    )
    .eq("country_code", countryCode).eq("is_default", true).maybeSingle();
  if (countryError) {
    return json(
      { error: "Country payment settings could not be loaded." },
      503,
    );
  }
  if (!country || !isLiveCountry(country)) {
    return json({
      error: "Payment collection is not enabled for your country.",
    }, 403);
  }

  let routeConfig;
  try {
    routeConfig = await getLiveRoute(
      admin,
      routeId,
      country.country_code,
      country.currency,
      method,
    );
  } catch (error) {
    return json({
      error: error instanceof Error
        ? error.message
        : "Payment route is unavailable.",
    }, 403);
  }
  const { data: price, error: priceError } = await admin.from(
    "activation_global_activation_prices",
  )
    .select(
      "package_code,fee_amount,commission_l1_ugx,commission_l2_ugx,commission_l3_ugx",
    )
    .eq("country_code", country.country_code).eq("currency", country.currency)
    .eq("package_code", "activation").maybeSingle();
  if (priceError || !price) {
    return json(
      { error: "Activation pricing is not configured." },
      priceError ? 503 : 403,
    );
  }

  let fx;
  try {
    fx = await fxToUgx(country.currency);
  } catch (error) {
    return json({
      error: error instanceof Error
        ? error.message
        : "The current exchange rate is unavailable.",
    }, 503);
  }
  const amount = Number(price.fee_amount);
  const accountingAmount = Math.round(amount * fx.rate * 100) / 100;
  const commissions = Number(price.commission_l1_ugx) +
    Number(price.commission_l2_ugx) + Number(price.commission_l3_ugx);
  if (
    !Number.isFinite(amount) || amount <= 0 ||
    !Number.isSafeInteger(Math.round(amount * 100)) ||
    !Number.isFinite(accountingAmount) || accountingAmount <= 0 ||
    !Number.isFinite(commissions) || commissions < 0 ||
    commissions > accountingAmount
  ) {
    return json({
      error: "Activation pricing or commission configuration is invalid.",
    }, 503);
  }

  const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
  const { data: quote, error: quoteError } = await admin.from(
    "activation_payment_quotes",
  ).insert({
    user_id: callerId,
    country_code: country.country_code,
    country_group: "international",
    package_code: "activation",
    payment_method: method,
    expected_amount: amount,
    currency: country.currency,
    accounting_amount_ugx: accountingAmount,
    commission_l1_ugx: price.commission_l1_ugx,
    commission_l2_ugx: price.commission_l2_ugx,
    commission_l3_ugx: price.commission_l3_ugx,
    fx_rate: fx.rate,
    fx_provider: "open.er-api.com",
    fx_as_of: fx.asOf,
    provider_route_id: routeConfig.route.id,
    network_code: routeConfig.route.network_code,
    expires_at: expiresAt,
  }).select("id").single();
  if (quoteError || !quote) {
    console.error(
      "Global activation quote creation failed:",
      quoteError?.message,
    );
    return json(
      { error: "A secure activation quote could not be created." },
      503,
    );
  }
  return json({
    ok: true,
    quote_id: quote.id,
    package_code: "activation",
    expected_amount: amount,
    currency: country.currency,
    accounting_amount_ugx: accountingAmount,
    fx_rate: fx.rate,
    fx_provider: "open.er-api.com",
    fx_as_of: fx.asOf,
    expires_at: expiresAt,
    country_code: country.country_code,
    payment_method: method,
    payment_display_name: routeConfig.route.display_name,
    provider_route_id: routeConfig.route.id,
    network_code: routeConfig.route.network_code,
  });
}

async function recordAttemptResponse(
  admin: Admin,
  reference: string,
  status: string,
  providerReference: string | null = null,
  failureReason: string | null = null,
) {
  const { data, error } = await admin.rpc(
    "record_configured_activation_response",
    {
      p_reference: reference,
      p_status: status,
      p_provider_reference: providerReference,
      p_failure_reason: failureReason,
    },
  );
  if (error) {
    throw new Error("The payment attempt status could not be safely recorded.");
  }
  return data;
}

async function storeHostedCheckoutUrl(
  admin: Admin,
  attemptId: string,
  checkoutUrl: string,
) {
  const { data, error } = await admin.rpc(
    "store_configured_activation_checkout_url",
    { p_attempt_id: attemptId, p_checkout_url: checkoutUrl },
  );
  if (error) {
    console.error("Hosted checkout URL storage failed:", error.message);
    return false;
  }
  return data?.stored === true;
}

async function startCollection(
  admin: Admin,
  caller: any,
  profile: any,
  countryCode: string,
  body: any,
  serviceUrl: string,
) {
  const quoteId = String(body?.quote_id || "");
  const payerPhone = typeof body?.payer_phone === "string"
    ? body.payer_phone.trim()
    : "";
  if (!isUuid(quoteId)) {
    return json({ error: "A valid activation quote is required." }, 400);
  }

  const { data: quote, error: quoteError } = await admin.from(
    "activation_payment_quotes",
  )
    .select("id,payment_method,country_code,currency,provider_route_id")
    .eq("id", quoteId).eq("user_id", caller.id).maybeSingle();
  if (quoteError) {
    return json({ error: "Activation quote could not be loaded." }, 503);
  }
  if (!quote || quote.country_code !== countryCode) {
    return json({
      error: "The activation quote is not valid for this account.",
    }, 403);
  }
  const method = quote.payment_method as GlobalPaymentMethod;
  if (method !== "mobile_money" && method !== "card") {
    return json({ error: "The payment method is invalid." }, 400);
  }
  if (method === "mobile_money" && (!payerPhone || payerPhone.length > 32)) {
    return json({
      error: "Enter the phone number registered to your Mobile Money account.",
    }, 400);
  }

  let routeConfig;
  try {
    routeConfig = await getLiveRoute(
      admin,
      quote.provider_route_id,
      countryCode,
      quote.currency,
      method,
    );
  } catch (error) {
    return json({
      error: error instanceof Error
        ? error.message
        : "Payment route is unavailable.",
    }, 403);
  }

  const { data: attempt, error: attemptError } = await admin.rpc(
    "create_configured_activation_attempt",
    {
      p_quote_id: quoteId,
      p_user_id: caller.id,
      p_payer_phone: method === "mobile_money" ? payerPhone : null,
    },
  );
  if (attemptError || !attempt?.success) {
    console.warn(
      "Configured activation attempt creation failed:",
      attemptError?.message || "Invalid RPC response.",
    );
    return json({
      error: attemptError?.message || "Payment request could not be created.",
    }, 400);
  }
  if (attempt.duplicate) {
    if (attempt.status === "completed") {
      return json({
        ok: true,
        duplicate: true,
        status: "verified",
        reference: attempt.reference,
      });
    }
    const { data: privateData } = await admin.from(
      "activation_payment_attempt_secure_data",
    )
      .select("checkout_url").eq("attempt_id", attempt.attempt_id)
      .maybeSingle();
    const checkoutUrl = method === "card" && privateData
      ? isSecureHostedCheckoutUrl(
        privateData.checkout_url,
        routeConfig.provider.checkout_hosts,
      )
      : null;
    return json({
      ok: true,
      duplicate: true,
      status: attempt.status,
      reference: attempt.reference,
      checkout_url: checkoutUrl || undefined,
      message:
        "This payment request already exists. Its verified status is being checked.",
    });
  }

  const secret = Deno.env.get("OBPAY_SECRET_KEY");
  if (!secret) {
    await recordAttemptResponse(
      admin,
      attempt.reference,
      "failed",
      null,
      "Provider credentials are not configured.",
    );
    return json({
      error: "The configured payment provider is temporarily unavailable.",
    }, 503);
  }
  const customerName = String(
    profile.username || caller.user_metadata?.username || "Payruxa Member",
  ).trim();
  const customerEmail = String(profile.contact_email || caller.email || "")
    .trim();
  const callbackUrl = serviceUrl.replace(/\/+$/, "") +
    "/functions/v1/activation-international-webhook";
  const metadata = {
    activation_attempt_id: attempt.attempt_id,
    user_id: caller.id,
    country_code: countryCode,
    provider_route_id: routeConfig.route.id,
    network_code: routeConfig.route.network_code,
  };
  const isCard = method === "card";
  const endpoint = isCard ? "/services/cards" : "/collect";
  const payload: Record<string, unknown> = {
    reference: attempt.reference,
    currency: attempt.currency,
    amount: Number(attempt.amount),
    customer_name: customerName,
    customer_email: customerEmail,
    callback_url: callbackUrl,
    redirect_url: frontendUrl,
    description: "Payruxa account activation",
    metadata,
  };
  if (isCard) {
    payload.payment_method = "card";
  } else {
    payload.phone_number = payerPhone;
    payload[routeConfig.provider.mobile_network_parameter] =
      attempt.provider_network_code;
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 20000);
  let response: Response;
  let result: any;
  try {
    response = await fetch(providerApi + endpoint, {
      method: "POST",
      headers: {
        Authorization: "Bearer " + secret,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    result = await response.json().catch(() => null);
  } catch {
    await recordAttemptResponse(
      admin,
      attempt.reference,
      "processing",
      null,
      "Provider response timed out; payment outcome is uncertain.",
    );
    return json({
      ok: true,
      status: "processing",
      reference: attempt.reference,
      message:
        "Payment status is being checked. Do not submit another payment.",
    });
  } finally {
    clearTimeout(timeout);
  }

  if (
    !result || response.status === 202 || response.status === 409 ||
    response.status >= 500
  ) {
    await recordAttemptResponse(
      admin,
      attempt.reference,
      "processing",
      null,
      "Provider returned an uncertain response.",
    );
    return json({
      ok: true,
      status: "processing",
      reference: attempt.reference,
      message:
        "Payment status is being checked. Do not submit another payment.",
    });
  }
  if (!response.ok || result.success !== true) {
    await recordAttemptResponse(
      admin,
      attempt.reference,
      "failed",
      null,
      String(result?.error || "Provider rejected the collection."),
    );
    return json({
      error:
        "The payment request could not be started. You can choose a payment method and try again.",
    }, 400);
  }

  const providerData = result.data;
  if (!providerData || providerData.reference !== attempt.reference) {
    await recordAttemptResponse(
      admin,
      attempt.reference,
      "processing",
      null,
      "Provider response did not contain the expected reference.",
    );
    return json({
      ok: true,
      status: "processing",
      reference: attempt.reference,
      message:
        "Payment status is being checked. Do not submit another payment.",
    });
  }
  const rawProviderReference = String(
    providerData.transaction_id || providerData.id || providerData.reference,
  );
  const providerReference = rawProviderReference.length <= 200
    ? rawProviderReference
    : attempt.reference;
  if (isCard) {
    const checkoutUrl = providerData.payment_method === "card"
      ? isSecureHostedCheckoutUrl(
        providerData.checkout_url,
        routeConfig.provider.checkout_hosts,
      )
      : null;
    if (!checkoutUrl) {
      await recordAttemptResponse(
        admin,
        attempt.reference,
        "processing",
        providerReference,
        "Hosted card response was incomplete or did not match the configured checkout host.",
      );
      return json({
        ok: true,
        status: "processing",
        reference: attempt.reference,
        message:
          "Card checkout is being verified. Do not submit another payment.",
      });
    }
    const recorded = await recordAttemptResponse(
      admin,
      attempt.reference,
      "pending",
      providerReference,
    );
    if (recorded?.status === "completed") {
      return json({
        ok: true,
        duplicate: true,
        status: "verified",
        reference: attempt.reference,
      });
    }
    if (
      !await storeHostedCheckoutUrl(
        admin,
        attempt.attempt_id,
        checkoutUrl,
      )
    ) {
      return json({
        ok: true,
        status: "processing",
        reference: attempt.reference,
        message:
          "Card checkout is being verified. Do not submit another payment.",
      });
    }
    return json({
      ok: true,
      status: "pending",
      reference: attempt.reference,
      checkout_url: checkoutUrl,
      message: "Continue to the provider's secure card checkout.",
    });
  }

  await recordAttemptResponse(
    admin,
    attempt.reference,
    "pending",
    providerReference,
  );
  return json({
    ok: true,
    status: "pending",
    reference: attempt.reference,
    prompt_sent: providerData.prompt_sent === true,
    message: String(
      providerData.message ||
        "Approve the Mobile Money prompt on your phone. Do not retry while payment is pending.",
    ),
  });
}

async function checkPayment(
  admin: Admin,
  callerId: string,
  countryCode: string,
) {
  const { data: attempt, error } = await admin.from(
    "activation_payment_attempts",
  )
    .select(
      "id,transaction_reference,expected_amount,currency,status,package_code,payment_method,country_code,provider_route_id,provider",
    )
    .eq("user_id", callerId).eq("country_code", countryCode)
    .eq("country_group", "international")
    .order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (error) return json({ error: "Payment status could not be loaded." }, 503);
  if (!attempt) return json({ ok: true, status: "not_in_progress" });

  const attemptDetails = {
    reference: attempt.transaction_reference,
    package_code: attempt.package_code,
    amount: Number(attempt.expected_amount),
    currency: attempt.currency,
    payment_method: attempt.payment_method,
  };
  if (attempt.status === "completed") {
    return json({ ok: true, status: "verified", ...attemptDetails });
  }
  if (["failed", "expired"].includes(attempt.status)) {
    return json({ ok: true, status: "failed", ...attemptDetails });
  }
  if (attempt.status === "disputed") {
    return json({ ok: true, status: "disputed", ...attemptDetails });
  }
  if (!["initiating", "pending", "processing"].includes(attempt.status)) {
    return json({ ok: true, status: "not_in_progress" });
  }

  const { data: route, error: routeError } = await admin.from(
    "activation_global_payment_routes",
  )
    .select("provider_code").eq("id", attempt.provider_route_id).maybeSingle();
  if (routeError || !route) {
    return json(
      { error: "Payment provider route could not be verified." },
      503,
    );
  }
  let provider;
  try {
    provider = await getProvider(admin, route.provider_code, false);
  } catch {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      ...attemptDetails,
    });
  }
  let checkoutUrl: string | null = null;
  if (attempt.payment_method === "card") {
    const { data: privateData, error: privateError } = await admin.from(
      "activation_payment_attempt_secure_data",
    )
      .select("checkout_url").eq("attempt_id", attempt.id).maybeSingle();
    if (privateError) {
      return json(
        { error: "Secure checkout details could not be loaded." },
        503,
      );
    }
    if (privateData) {
      checkoutUrl = isSecureHostedCheckoutUrl(
        privateData.checkout_url,
        provider.checkout_hosts,
      );
    }
  }

  const secret = Deno.env.get("OBPAY_SECRET_KEY");
  if (!secret) {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      checkout_url: checkoutUrl || undefined,
      ...attemptDetails,
    });
  }
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8000);
  let lookup: Response;
  let body: any;
  try {
    lookup = await fetch(
      providerApi + "/transactions/" +
        encodeURIComponent(attempt.transaction_reference),
      {
        headers: {
          Authorization: "Bearer " + secret,
          Accept: "application/json",
        },
        signal: controller.signal,
      },
    );
    body = await lookup.json().catch(() => ({}));
  } catch {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      checkout_url: checkoutUrl || undefined,
      ...attemptDetails,
    });
  } finally {
    clearTimeout(timeout);
  }
  if (!lookup.ok || body?.success !== true || !body?.data) {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      checkout_url: checkoutUrl || undefined,
      ...attemptDetails,
    });
  }

  const method = attempt.payment_method as GlobalPaymentMethod;
  const providerData = body.data;
  const normalizedStatus = normalizeProviderStatus(method, providerData.status);
  if (
    providerData.reference !== attempt.transaction_reference ||
    providerData.type !== "collection" || providerData.payment_method !== method
  ) {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      checkout_url: checkoutUrl || undefined,
      ...attemptDetails,
    });
  }
  if (
    method === "card" && !checkoutUrl &&
    typeof providerData.checkout_url === "string"
  ) {
    checkoutUrl = isSecureHostedCheckoutUrl(
      providerData.checkout_url,
      provider.checkout_hosts,
    );
    if (checkoutUrl) {
      if (!await storeHostedCheckoutUrl(admin, attempt.id, checkoutUrl)) {
        checkoutUrl = null;
      }
    }
  }
  if (normalizedStatus === "pending") {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      checkout_url: checkoutUrl || undefined,
      ...attemptDetails,
    });
  }
  const amount = Number(providerData.amount);
  if (!Number.isFinite(amount)) {
    return json({
      ok: true,
      status: attempt.status,
      pending: true,
      checkout_url: checkoutUrl || undefined,
      ...attemptDetails,
    });
  }
  const verified = matchesConfiguredTransaction(providerData, {
    reference: attempt.transaction_reference,
    amount: Number(attempt.expected_amount),
    currency: attempt.currency,
    paymentMethod: method,
  });
  const transactionId = String(
    providerData.transaction_id || providerData.id || providerData.reference,
  );
  const { data: processed, error: processError } = await admin.rpc(
    "process_configured_activation_status",
    {
      p_reference: attempt.transaction_reference,
      p_status: normalizedStatus,
      p_amount: amount,
      p_currency: String(providerData.currency || ""),
      p_provider_transaction_id: transactionId,
      p_verification_source: "provider_status_lookup",
    },
  );
  if (processError) {
    console.error(
      "Configured activation payment could not be finalized:",
      processError.message,
    );
    return json({
      error:
        "Verified payment could not be finalized. Check again shortly; do not pay again.",
    }, 503);
  }
  const outcome = String(processed?.outcome || "");
  if (
    outcome === "activated" || outcome === "duplicate_completed_transaction"
  ) {
    return json({
      ok: true,
      status: "verified",
      ...attemptDetails,
      result: processed,
    });
  }
  if (outcome === "collection_failed") {
    return json({ ok: true, status: "failed", ...attemptDetails });
  }
  if (
    outcome === "amount_or_currency_mismatch" ||
    outcome === "member_already_has_activation"
  ) {
    return json({ ok: true, status: "disputed", ...attemptDetails });
  }
  if (!verified && outcome !== "terminal_attempt_unchanged") {
    return json({ ok: true, status: "disputed", ...attemptDetails });
  }
  return json({
    ok: true,
    status: "pending",
    pending: true,
    checkout_url: checkoutUrl || undefined,
    ...attemptDetails,
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  try {
    const token = (req.headers.get("Authorization") || "").replace(
      /^Bearer\s+/i,
      "",
    );
    if (!token) return json({ error: "Sign in to continue." }, 401);
    const serviceUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!serviceUrl || !serviceKey) {
      return json(
        { error: "Payment service is temporarily unavailable." },
        503,
      );
    }
    const auth = await fetch(serviceUrl.replace(/\/$/, "") + "/auth/v1/user", {
      headers: {
        Authorization: "Bearer " + token,
        apikey: serviceKey,
        Accept: "application/json",
      },
    });
    if (!auth.ok) {
      return json({ error: "Your sign-in could not be verified." }, 401);
    }
    const caller = await auth.json();
    if (!caller?.id) {
      return json({ error: "Your sign-in could not be verified." }, 401);
    }
    const admin = createClient<any>(serviceUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const limited = await rateLimit(admin, caller.id, serviceKey);
    if (limited.error) {
      console.error(
        "International activation rate limit failed:",
        limited.error.message,
      );
      return json(
        { error: "Payment service is temporarily unavailable." },
        503,
      );
    }
    if (limited.data !== true) {
      return json(
        { error: "Too many payment requests. Wait and try again." },
        429,
      );
    }

    let body: any;
    try {
      body = await readJsonBody(req);
    } catch (error) {
      return json({
        error: error instanceof Error ? error.message : "Invalid request body.",
      }, error instanceof RangeError ? 413 : 400);
    }
    const action = String(body?.action || "");
    if (
      !["get_options", "quote", "collect", "check", "dispatch_emails"].includes(
        action,
      )
    ) {
      return json({ error: "Unsupported payment action." }, 400);
    }
    const { data: profile, error: profileError } = await admin.from("profiles")
      .select("country_code,country,phone,username,contact_email")
      .eq("id", caller.id).maybeSingle();
    if (profileError || !profile) {
      return json(
        { error: "Your country profile could not be verified." },
        400,
      );
    }
    const countryCode = String(profile.country_code || "").trim().toUpperCase();
    if (!/^[A-Z]{2}$/.test(countryCode)) {
      return json({ error: "A valid registered country is required." }, 403);
    }
    if (countryCode === "UG") {
      return json({
        error: "Uganda uses its existing protected payment checkout.",
      }, 403);
    }
    if (
      caller.app_metadata?.role === "admin" &&
      ["quote", "collect"].includes(action)
    ) {
      return json({
        error:
          "Administrator accounts cannot submit member activation payments.",
      }, 403);
    }

    const { data: africaCountry, error: africaError } = await admin.from(
      "obpay_africa_country_settings",
    )
      .select("country_code").eq("country_code", countryCode).maybeSingle();
    if (africaError) {
      return json(
        { error: "Payment country routing could not be verified." },
        503,
      );
    }
    if (africaCountry) {
      if (action === "get_options") {
        return await getAfricaOptionsWithCard(
          admin,
          countryCode,
          serviceUrl,
          serviceKey,
          token,
        );
      }
      if (action === "quote" && body?.payment_method === "card") {
        return await createQuote(admin, caller.id, countryCode, body);
      }
      if (action === "collect") {
        const quoteId = String(body?.quote_id || "");
        const { data: quote, error: quoteError } = await admin.from(
          "activation_payment_quotes",
        )
          .select("payment_method,country_code")
          .eq("id", quoteId).eq("user_id", caller.id).maybeSingle();
        if (quoteError) {
          return json({ error: "Activation quote could not be loaded." }, 503);
        }
        if (
          quote?.payment_method === "card" &&
          quote.country_code === countryCode
        ) {
          return await startCollection(
            admin,
            caller,
            profile,
            countryCode,
            body,
            serviceUrl,
          );
        }
      }
      if (action === "check") {
        const globalCheck = await checkPayment(admin, caller.id, countryCode);
        const globalResult = await globalCheck.json().catch(() => ({}));
        if (
          globalCheck.status !== 200 ||
          globalResult.status !== "not_in_progress"
        ) {
          return json(globalResult, globalCheck.status);
        }
      }
      if (action === "dispatch_emails") {
        const activationId = String(body?.activation_id || "");
        const { data: activation, error: activationError } = await admin.from(
          "activation_payment_submissions",
        )
          .select("country_group")
          .eq("id", activationId)
          .eq("user_id", caller.id)
          .maybeSingle();
        if (activationError) {
          return json({
            error: "Activation notification ownership could not be verified.",
          }, 503);
        }
        if (activation?.country_group === "international") {
          return await sendActivationEmails(admin, activationId, caller.id);
        }
      }
      return await proxyAfrica(body, serviceUrl, serviceKey, token);
    }
    if (action === "get_options") {
      return await listGlobalOptions(admin, countryCode);
    }
    if (action === "dispatch_emails") {
      return await sendActivationEmails(
        admin,
        String(body?.activation_id || ""),
        caller.id,
      );
    }
    if (action === "check") {
      return await checkPayment(admin, caller.id, countryCode);
    }
    if (action === "quote") {
      return await createQuote(admin, caller.id, countryCode, body);
    }
    return await startCollection(
      admin,
      caller,
      profile,
      countryCode,
      body,
      serviceUrl,
    );
  } catch (error) {
    console.error("International activation checkout failed:", error);
    return json({ error: "Payment service is temporarily unavailable." }, 500);
  }
});
