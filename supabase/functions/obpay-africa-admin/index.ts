import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";
import {
  isAfricaCountryCurrency,
  liveCollectionCountries,
} from "../obpay-africa-activation/country.ts";

const cors = {
  "Access-Control-Allow-Origin": "https://world-inc-dev.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const enabledCollectionCountries = () => new Set(
  liveCollectionCountries(Deno.env.get("OBPAY_LIVE_COLLECTION_COUNTRIES")),
);
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
});
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  try {
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (!token) return json({ error: "Sign in as an administrator." }, 401);
    const url = Deno.env.get("SUPABASE_URL"), anon = Deno.env.get("SUPABASE_ANON_KEY");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anon || !service) return json({ error: "Admin service is not configured." }, 503);
    const callerClient = createClient(url, anon, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: authData, error: authError } = await callerClient.auth.getUser(token);
    const caller = authData?.user;
    if (authError || !caller || caller.app_metadata?.role !== "admin") return json({ error: "Administrator authorization required." }, 403);
    const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
    const body = await req.json();
    const action = String(body?.action || "");
    if (action === "list") {
      const allowedCountries = enabledCollectionCountries();
      const [countries, prices] = await Promise.all([
        admin.from("obpay_africa_country_settings").select("*").order("country_name"),
        admin.from("obpay_africa_activation_prices").select("*").order("country_code"),
      ]);
      if (countries.error || prices.error) return json({ error: "Africa payment settings could not be loaded." }, 503);
      return json({
        ok: true,
        countries: (countries.data || []).map(country => ({
          ...country,
          provider_live_collection_allowed: allowedCountries.has(String(country.country_code).toUpperCase()) &&
            isAfricaCountryCurrency(country.country_code, country.currency),
        })),
        prices: prices.data || [],
      });
    }
    if (action !== "save") return json({ error: "Unsupported admin action." }, 400);
    const code = String(body?.country_code || "").trim().toUpperCase();
    if (!/^[A-Z]{2}$/.test(code) || code === "UG") return json({ error: "Uganda is protected and cannot be changed here." }, 403);
    const { data: current, error: currentError } = await admin.from("obpay_africa_country_settings")
      .select("country_code,currency,pricing_region,merchant_live_confirmed").eq("country_code", code).maybeSingle();
    if (currentError) return json({ error: "Country configuration could not be verified." }, 503);
    if (!current) return json({ error: "Unknown country configuration." }, 404);
    if (!isAfricaCountryCurrency(code, current.currency)) {
      return json({ error: "The country currency does not match the supported Africa configuration." }, 503);
    }
    const pricingRegion = String(body?.pricing_region || "").trim();
    const commissions = [Number(body?.commission_l1_ugx), Number(body?.commission_l2_ugx), Number(body?.commission_l3_ugx)];
    const collectionEnabled = body?.collection_enabled === true;
    const payoutEnabled = false;
    if (body?.payout_enabled === true) return json({ error: "Automatic payouts are outside the rollout. Withdrawals are reviewed and paid manually by administrators." }, 400);
    const liveConfirmed = body?.merchant_live_confirmed === true;
    if (!["east_africa", "other_africa", "international"].includes(pricingRegion) ||
        commissions.some(x => !Number.isSafeInteger(x) || x < 0 || x > 1_000_000_000)) {
      return json({ error: "Choose a valid pricing region and enter valid whole-UGX commissions." }, 400);
    }
    if (collectionEnabled && current.currency === "USD") {
      return json({ error: "ObPay's USD wallet is documented for card and crypto, not local mobile-money collections." }, 403);
    }
    if (collectionEnabled && !enabledCollectionCountries().has(code)) {
      return json({ error: "This country is not on the server-side ObPay live collection allowlist. Obtain written merchant confirmation, then configure OBPAY_LIVE_COLLECTION_COUNTRIES before enabling it." }, 403);
    }
    if ((collectionEnabled || payoutEnabled) && !liveConfirmed) {
      return json({ error: "Confirm live ObPay merchant support before enabling activation collections." }, 400);
    }
    const { error: priceError } = await admin.from("obpay_africa_activation_prices").upsert({
      country_code: code, package_code: "activation",
      commission_l1_ugx: commissions[0], commission_l2_ugx: commissions[1], commission_l3_ugx: commissions[2],
      updated_at: new Date().toISOString(), updated_by: caller.id,
    }, { onConflict: "country_code,package_code" });
    if (priceError) return json({ error: "Country activation price could not be saved." }, 503);
    const { data: updated, error: settingsError } = await admin.from("obpay_africa_country_settings").update({
      pricing_region: pricingRegion,
      collection_enabled: collectionEnabled, payout_enabled: payoutEnabled,
      merchant_live_confirmed: liveConfirmed,
      merchant_live_confirmed_at: liveConfirmed ? new Date().toISOString() : null,
      updated_at: new Date().toISOString(), updated_by: caller.id,
    }).eq("country_code", code).select("*").single();
    if (settingsError) return json({ error: "Country payment settings could not be saved." }, 503);
    const { error: auditError } = await admin.from("admin_audit_logs").insert({
      admin_id: caller.id, action: "obpay_africa_country_config_updated",
      target_type: "payment_country", target_id: null,
      details: { country_code: code, currency: current.currency, pricing_region: pricingRegion, collection_enabled: collectionEnabled,
        payout_enabled: payoutEnabled, merchant_live_confirmed: liveConfirmed },
    });
    if (auditError) {
      console.error("Africa payment settings saved but audit entry failed:", auditError.message);
      return json({
        error: "Settings may have been saved, but audit logging failed. Verify the current country settings before retrying.",
      }, 503);
    }
    return json({ ok: true, country: updated });
  } catch (error) {
    console.error("ObPay Africa admin configuration failed:", error);
    return json({ error: "Africa payment settings could not be saved." }, 500);
  }
});
