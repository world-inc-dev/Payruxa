import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";
import {
  isAfricaCountryCode,
  isAfricaCountryCurrency,
  liveCollectionCountries,
} from "./country.ts";

const cors = {
  "Access-Control-Allow-Origin": "https://world-inc-dev.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
});
const isUuid = (value: string) => /^[0-9a-f-]{36}$/i.test(value);
const enabledCollectionCountries = () => new Set(
  liveCollectionCountries(Deno.env.get("OBPAY_LIVE_COLLECTION_COUNTRIES")),
);

async function fxToUgx(currency: string) {
  if (currency === "UGX") return { rate: 1, asOf: new Date().toISOString() };
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8000);
  try {
    const response = await fetch("https://open.er-api.com/v6/latest/" + encodeURIComponent(currency), {
      headers: { Accept: "application/json" }, signal: controller.signal,
    });
    if (!response.ok) throw new Error("The current exchange rate is unavailable.");
    const body = await response.json();
    const rate = Number(body?.rates?.UGX);
    const updated = Number(body?.time_last_update_unix);
    const asOf = new Date(updated * 1000);
    if (body?.result !== "success" || body?.base_code !== currency ||
        !Number.isFinite(rate) || rate <= 0 || !Number.isFinite(updated) ||
        asOf.getTime() < Date.now() - 48 * 60 * 60 * 1000 ||
        asOf.getTime() > Date.now() + 5 * 60 * 1000) {
      throw new Error("The current exchange rate is stale or invalid.");
    }
    return { rate, asOf: asOf.toISOString() };
  } finally { clearTimeout(timeout); }
}

async function regionalActivationPrice(region: string, currency: string) {
  const localFx = await fxToUgx(currency);
  let baseAmount: number;
  let baseCurrency: string;
  let baseFx: { rate: number; asOf: string };
  if (region === "east_africa") {
    baseAmount = 19500; baseCurrency = "UGX"; baseFx = { rate: 1, asOf: new Date().toISOString() };
  } else if (region === "other_africa") {
    baseAmount = 20500; baseCurrency = "UGX"; baseFx = { rate: 1, asOf: new Date().toISOString() };
  } else if (region === "international") {
    baseAmount = 10; baseCurrency = "USD";
    baseFx = currency === "USD" ? localFx : await fxToUgx("USD");
  } else {
    throw new Error("The activation pricing region is not configured.");
  }
  const baseUgx = baseAmount * baseFx.rate;
  const amount = Math.max(1, Math.round(baseUgx / localFx.rate));
  const accountingAmountUgx = Math.round(amount * localFx.rate * 100) / 100;
  return { amount, accountingAmountUgx, fx: localFx, baseUgx, baseAmount, baseCurrency, baseFx };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  try {
    const length = Number(req.headers.get("content-length") || 0);
    if (length > 8192) return json({ error: "Request is too large." }, 413);
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (!token) return json({ error: "Sign in to continue." }, 401);
    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceKey) return json({ error: "Payment service is temporarily unavailable." }, 503);

    const auth = await fetch(url.replace(/\/$/, "") + "/auth/v1/user", {
      headers: { Authorization: "Bearer " + token, apikey: serviceKey, Accept: "application/json" },
    });
    if (!auth.ok) return json({ error: "Your sign-in could not be verified." }, 401);
    const caller = await auth.json();
    if (!caller?.id) return json({ error: "Your sign-in could not be verified." }, 401);
    const admin = createClient<any>(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

    const rateBytes = new TextEncoder().encode("obpay-africa-activation:" + caller.id + ":" + serviceKey);
    const rateDigest = await crypto.subtle.digest("SHA-256", rateBytes);
    const rateHash = Array.from(new Uint8Array(rateDigest), b => b.toString(16).padStart(2, "0")).join("");
    const { data: allowed, error: rateError } = await admin.rpc("consume_edge_rate_limit", {
      p_key_hash: rateHash, p_limit: 25, p_window_seconds: 900,
    });
    if (rateError || allowed !== true) return json({ error: "Too many requests or payment service unavailable. Try again shortly." }, rateError ? 503 : 429);

    const body = await req.json();
    const action = String(body?.action || "");
    if (!["get_options", "quote", "collect", "check", "dispatch_emails"].includes(action)) return json({ error: "Unsupported action." }, 400);

    const { data: profile, error: profileError } = await admin.from("profiles")
      .select("country_code,country,phone,username,contact_email")
      .eq("id", caller.id).maybeSingle();
    if (profileError || !profile) return json({ error: "Your country profile could not be verified." }, 400);
    const countryCode = String(profile.country_code || "").trim().toUpperCase();
    if (!/^[A-Z]{2}$/.test(countryCode) || countryCode === "UG") {
      return json({ error: countryCode === "UG"
        ? "Uganda uses its existing protected payment checkout."
        : "A valid non-Uganda country code is required." }, 403);
    }
    if (!isAfricaCountryCode(countryCode)) {
      return json({ error: "This country is not supported by the Africa Mobile Money rollout." }, 403);
    }

    if (action === "dispatch_emails") {
      const activationId = String(body?.activation_id || "");
      if (!isUuid(activationId)) return json({ error: "A valid activation reference is required." }, 400);
      const { data: activation, error: activationError } = await admin.from("activation_payment_submissions")
        .select("id,user_id,status,country_code").eq("id", activationId).maybeSingle();
      if (activationError) return json({ error: "Activation notification ownership could not be verified." }, 503);
      if (!activation || activation.status !== "verified") {
        return json({ error: "Only a verified Africa activation can send notifications." }, 403);
      }
      if (activation.user_id !== caller.id) {
        const { data: target, error: targetError } = await admin.from("profiles")
          .select("referred_by").eq("id", activation.user_id).maybeSingle();
        if (targetError) return json({ error: "Activation notification ownership could not be verified." }, 503);
        if (target?.referred_by !== caller.id) {
          return json({ error: "You cannot send notifications for this activation." }, 403);
        }
      }
      const { data: queued, error: queueError } = await admin.from("email_outbox")
        .select("id,recipient_email,subject,html_body,text_body,attempts,idempotency_key")
        .eq("activation_submission_id", activationId).eq("status", "pending").order("created_at", { ascending: true });
      if (queueError) return json({ error: "Activation notifications could not be loaded." }, 503);
      const apiKey = Deno.env.get("RESEND_API_KEY"), sender = Deno.env.get("PAYRUXA_FROM_EMAIL");
      if (!apiKey || !sender) return json({ ok: true, queued: queued?.length || 0, setup_required: true });
      let sent = 0;
      for (const item of queued || []) {
        try {
          const mail = await fetch("https://api.resend.com/emails", {
            method: "POST",
            headers: { Authorization: "Bearer " + apiKey, "Content-Type": "application/json", "Idempotency-Key": String(item.idempotency_key || item.id) },
            body: JSON.stringify({ from: sender, to: [item.recipient_email], subject: item.subject, html: item.html_body, text: item.text_body }),
          });
          const mailBody = await mail.json().catch(() => ({}));
          if (!mail.ok) throw new Error(mailBody?.message || "Email provider rejected the message.");
          const { error: updateError } = await admin.from("email_outbox").update({
            status: "sent", attempts: Number(item.attempts || 0) + 1,
            sent_at: new Date().toISOString(), last_error: null,
          }).eq("id", item.id).eq("status", "pending");
          if (updateError) throw updateError;
          sent++;
        } catch (mailError) {
          await admin.from("email_outbox").update({
            attempts: Number(item.attempts || 0) + 1, last_error: String(mailError).slice(0, 1000),
          }).eq("id", item.id).eq("status", "pending");
        }
      }
      return json({ ok: true, sent, queued: (queued || []).length - sent });
    }

    if (action === "check") {
      const { data: attempt, error } = await admin.from("activation_payment_attempts")
        .select("transaction_reference,expected_amount,currency,status,package_code,payment_method,country_code,country_group")
        .eq("user_id", caller.id).eq("country_code", countryCode).eq("country_group", "africa")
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
      if (attempt.status === "completed") return json({ ok: true, status: "verified", ...attemptDetails });
      if (["failed", "expired"].includes(attempt.status)) return json({ ok: true, status: "failed", ...attemptDetails });
      if (attempt.status === "disputed") return json({ ok: true, status: "disputed", ...attemptDetails });
      if (!["initiating", "pending", "processing"].includes(attempt.status)) {
        return json({ ok: true, status: "not_in_progress" });
      }
      const secret = Deno.env.get("OBPAY_SECRET_KEY");
      if (!secret) return json({ ok: true, status: attempt.status, pending: true, verification_unavailable: true, ...attemptDetails });
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 8000);
      let response: Response, result: any;
      try {
        response = await fetch("https://obpay.online/api/public/v1/transactions/" + encodeURIComponent(attempt.transaction_reference), {
          headers: { Authorization: "Bearer " + secret, Accept: "application/json" }, signal: controller.signal,
        });
        result = await response.json().catch(() => ({}));
      } catch {
        return json({ ok: true, status: attempt.status, pending: true, ...attemptDetails });
      } finally { clearTimeout(timeout); }
      if (!response.ok || result?.success !== true || !result?.data ||
          result.data.reference !== attempt.transaction_reference ||
          result.data.type !== "collection") {
        return json({ ok: true, status: attempt.status, pending: true, ...attemptDetails });
      }
      const status = String(result.data.status || "").toLowerCase();
      if (!["success", "failed"].includes(status)) return json({ ok: true, status: "pending", pending: true, ...attemptDetails });
      const processed = await admin.rpc("process_obpay_africa_activation_status", {
        p_reference: attempt.transaction_reference, p_status: status,
        p_amount: Number(result.data.amount), p_currency: String(result.data.currency || ""),
      });
      if (processed.error) return json({ error: "Verified payment could not be finalized. Do not pay again; check again shortly." }, 503);
      const outcome = String(processed.data?.outcome || "");
      if (outcome === "activated" || outcome === "duplicate_completed_transaction") return json({ ok: true, status: "verified", ...attemptDetails, result: processed.data });
      if (outcome === "collection_failed") return json({ ok: true, status: "failed", ...attemptDetails });
      if (outcome === "amount_or_currency_mismatch" || outcome === "member_already_has_activation") return json({ ok: true, status: "disputed", ...attemptDetails });
      return json({ ok: true, status: "pending", pending: true, ...attemptDetails });
    }

    const { data: config, error: configError } = await admin.from("obpay_africa_country_settings")
      .select("country_code,country_name,currency,pricing_region,collection_enabled,payment_method,phone_country_prefix,phone_national_length")
      .eq("country_code", countryCode).maybeSingle();
    if (configError) return json({ error: "Country payment settings could not be loaded." }, 503);
    if (!config) return json({ error: "ObPay is not configured for your country yet." }, 404);
    if (!isAfricaCountryCurrency(countryCode, config.currency)) {
      console.error("Africa country currency configuration does not match the rollout map:", countryCode);
      return json({ error: "Country payment configuration is invalid. Contact support." }, 503);
    }

    const { data: price, error: priceError } = await admin.from("obpay_africa_activation_prices")
      .select("package_code,fee_amount,commission_l1_ugx,commission_l2_ugx,commission_l3_ugx")
      .eq("country_code", countryCode).eq("package_code", "activation").maybeSingle();
    if (priceError) return json({ error: "Activation pricing could not be loaded." }, 503);

    if (action === "get_options" || action === "quote") {
      if (!price) return json({ error: "Activation commissions have not been configured for this country." }, 503);
      const providerAllowed = enabledCollectionCountries().has(countryCode) && config.currency !== "USD";
      if (action === "quote" && (config.collection_enabled !== true || !providerAllowed)) {
        return json({ error: config.currency === "USD"
          ? "ObPay's USD wallet is not available for local mobile-money collections."
          : "Live ObPay collection has not been authorized for this country on this merchant account." }, 403);
      }
      if (action === "quote" && (String(body?.package_code || "").toLowerCase() !== "activation" ||
          String(body?.payment_method || "") !== "mobile_money")) return json({ error: "Select a valid activation package and payment method." }, 400);
      const regional = await regionalActivationPrice(String(config.pricing_region || ""), config.currency);
      const amount = regional.amount;
      const accountingAmount = regional.accountingAmountUgx;
      const commissions = Number(price.commission_l1_ugx) + Number(price.commission_l2_ugx) + Number(price.commission_l3_ugx);
      if (!Number.isSafeInteger(amount) || amount <= 0 || !Number.isFinite(accountingAmount) ||
          accountingAmount <= 0 || commissions > accountingAmount) {
        return json({ error: "The regional activation price or commission configuration is invalid." }, 503);
      }
      if (action === "get_options") {
        return json({
          ok: true, country: config.country_name, country_code: countryCode,
          pricing_region: config.pricing_region, regional_base_ugx: regional.baseUgx,
          currency: config.currency, collection_enabled: config.collection_enabled === true && providerAllowed,
          packages: [{
            package_code: "activation", fee_amount: amount, fee_currency: config.currency,
            commission_l1_ugx: Number(price.commission_l1_ugx),
            commission_l2_ugx: Number(price.commission_l2_ugx),
            commission_l3_ugx: Number(price.commission_l3_ugx),
          }],
          channels: config.collection_enabled && providerAllowed ? [{
            payment_method: "mobile_money", currency: config.currency,
            display_name: "Mobile Money", instructions: {},
          }] : [],
          unavailable_reason: config.collection_enabled && providerAllowed ? null : "Live ObPay collection is not enabled and authorized for this country on this merchant account.",
        });
      }
      const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
      const { data: quote, error } = await admin.from("activation_payment_quotes").insert({
        user_id: caller.id, country_code: countryCode, country_group: "africa",
        package_code: "activation", payment_method: "mobile_money",
        expected_amount: amount, currency: config.currency, accounting_amount_ugx: accountingAmount,
        commission_l1_ugx: price.commission_l1_ugx, commission_l2_ugx: price.commission_l2_ugx,
        commission_l3_ugx: price.commission_l3_ugx, fx_rate: regional.fx.rate,
        fx_provider: "open.er-api.com", fx_as_of: regional.fx.asOf,
        pricing_base_amount: regional.baseAmount, pricing_base_currency: regional.baseCurrency,
        pricing_base_fx_rate: regional.baseFx.rate, pricing_base_fx_as_of: regional.baseFx.asOf,
        expires_at: expiresAt,
      }).select("id").single();
      if (error || !quote) return json({ error: "A secure activation quote could not be created." }, 503);
      return json({
        ok: true, quote_id: quote.id, package_code: "activation",
        expected_amount: amount, currency: config.currency, regional_base_ugx: regional.baseUgx,
        pricing_base_amount: regional.baseAmount, pricing_base_currency: regional.baseCurrency,
        pricing_base_fx_rate: regional.baseFx.rate, pricing_base_fx_as_of: regional.baseFx.asOf,
        accounting_amount_ugx: accountingAmount, fx_rate: regional.fx.rate,
        fx_provider: "open.er-api.com", fx_as_of: regional.fx.asOf,
        expires_at: expiresAt, country_code: countryCode, payment_method: "mobile_money", payment_display_name: "Mobile Money",
      });
    }

    if (config.collection_enabled !== true || !price ||
        !enabledCollectionCountries().has(countryCode) || config.currency === "USD") {
      return json({ error: "Live ObPay collection is not authorized for this country and currency on this merchant account." }, 403);
    }
    const quoteId = String(body?.quote_id || "");
    const payerPhone = String(body?.payer_phone || "").trim();
    if (!isUuid(quoteId) || !payerPhone || payerPhone.length > 32) return json({ error: "Enter a valid quote and registered mobile-money number." }, 400);
    const secret = Deno.env.get("OBPAY_SECRET_KEY");
    if (!secret) return json({ error: "Automatic Mobile Money payment is temporarily unavailable." }, 503);
    const { data: attempt, error: attemptError } = await admin.rpc("create_obpay_africa_activation_attempt", {
      p_quote_id: quoteId, p_user_id: caller.id, p_payer_phone: payerPhone,
    });
    if (attemptError || !attempt?.success) return json({ error: attemptError?.message || "Payment request could not be created." }, 400);

    const { error: pendingError } = await admin.rpc("record_obpay_collection_response", {
      p_reference: attempt.reference, p_status: "initiating", p_provider_reference: null, p_failure_reason: null,
    });
    if (pendingError) console.warn("Could not confirm Africa payment attempt state:", pendingError.message);

    const customerName = String(profile.username || caller.user_metadata?.username || "Payruxa Member").trim();
    const customerEmail = String(profile.contact_email || caller.email || "").trim();
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 20000);
    let response: Response, result: any;
    try {
      response = await fetch("https://obpay.online/api/public/v1/collect", {
        method: "POST",
        headers: { Authorization: "Bearer " + secret, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({
          reference: attempt.reference, currency: attempt.currency, amount: Number(attempt.amount),
          phone_number: payerPhone, customer_name: customerName, customer_email: customerEmail,
          callback_url: url.replace(/\/+$/, "") + "/functions/v1/obpay-africa-webhook",
          redirect_url: "https://world-inc-dev.github.io/Payruxa/",
          description: "Payruxa account activation",
          metadata: { activation_attempt_id: attempt.attempt_id, user_id: caller.id, country_code: countryCode },
        }),
        signal: controller.signal,
      });
      result = await response.json().catch(() => null);
    } catch {
      await admin.rpc("record_obpay_collection_response", {
        p_reference: attempt.reference, p_status: "processing", p_provider_reference: null,
        p_failure_reason: "ObPay response timed out; payment outcome is uncertain.",
      });
      return json({ ok: true, status: "processing", reference: attempt.reference, message: "Payment status is being checked. Do not submit another payment." });
    } finally { clearTimeout(timeout); }

    if (!result) {
      await admin.rpc("record_obpay_collection_response", {
        p_reference: attempt.reference, p_status: "processing", p_provider_reference: null,
        p_failure_reason: "ObPay returned an unreadable response.",
      });
      return json({ ok: true, status: "processing", reference: attempt.reference, message: "Payment status is being checked. Do not submit another payment." });
    }
    if (response.status === 202 || response.status === 409 || response.status >= 500) {
      await admin.rpc("record_obpay_collection_response", {
        p_reference: attempt.reference, p_status: "processing", p_provider_reference: null,
        p_failure_reason: String(result.error || "ObPay returned an uncertain response."),
      });
      return json({ ok: true, status: "processing", reference: attempt.reference, message: "ObPay is checking this request. Do not retry while pending." });
    }
    if (!response.ok || result.success !== true) {
      await admin.rpc("record_obpay_collection_response", {
        p_reference: attempt.reference, p_status: "failed", p_provider_reference: null,
        p_failure_reason: String(result.error || "ObPay rejected the collection."),
      });
      return json({ error: "The payment request could not be started. Check the number and try again." }, 400);
    }
    const recorded = await admin.rpc("record_obpay_collection_response", {
      p_reference: attempt.reference, p_status: "pending",
      p_provider_reference: String(result.data?.reference || attempt.reference), p_failure_reason: null,
    });
    if (recorded.error) console.error("Africa collection response could not be recorded:", recorded.error.message);
    return json({
      ok: true, status: "pending", reference: attempt.reference,
      prompt_sent: result.data?.prompt_sent === true,
      message: String(result.data?.message || "Approve the payment prompt on your phone. Do not retry while pending."),
    });
  } catch (error) {
    console.error("Africa activation checkout failed:", error);
    return json({ error: error instanceof Error ? error.message : "Payment service is temporarily unavailable." }, 500);
  }
});
