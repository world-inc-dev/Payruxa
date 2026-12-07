import {
  isAfricaPaymentReference,
  matchesVerifiedAfricaTransaction,
  parseAfricaWebhook,
  verifyAfricaWebhookSignature,
} from "./verification.ts";

async function sign(body: string, secret: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body)),
  );
  return Array.from(signature, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

const reference = "AF-OBP-0123456789ABCDEF0123456789ABCDEF";

Deno.test("accepts valid Africa payment references and rejects prefix-only references", () => {
  if (!isAfricaPaymentReference(reference) ||
      isAfricaPaymentReference("AF-OBP-123") ||
      isAfricaPaymentReference("GB-OBP-0123456789ABCDEF0123456789ABCDEF")) {
    throw new Error("Africa references must match the generated AF-OBP format exactly.");
  }
});

Deno.test("verifies signatures against the exact raw webhook body", async () => {
  const body = JSON.stringify({
    event: "collection.success",
    data: { reference, type: "collection", status: "success", amount: 19500, currency: "KES" },
  });
  const signature = await sign(body, "whsec_test_only");
  if (!await verifyAfricaWebhookSignature(body, signature, "whsec_test_only") ||
      await verifyAfricaWebhookSignature(body.replace("19500", "1"), signature, "whsec_test_only") ||
      await verifyAfricaWebhookSignature(body, signature, "") ||
      await verifyAfricaWebhookSignature(body, "invalid", "whsec_test_only")) {
    throw new Error("Valid raw-body signatures should pass and malformed/tampered signatures should fail.");
  }
});

Deno.test("validates event status, payment fields, and exact transaction match", () => {
  const raw = JSON.stringify({
    event: "collection.success",
    data: { reference, type: "collection", status: "success", amount: 19500, currency: "KES" },
  });
  const parsed = parseAfricaWebhook(raw);
  if (parsed.kind !== "collection") throw new Error("Expected a valid collection event.");

  const matching = {
    reference,
    type: "collection",
    status: "success",
    amount: "19500",
    currency: "kes",
  };
  if (!matchesVerifiedAfricaTransaction(matching, parsed.event) ||
      matchesVerifiedAfricaTransaction({ ...matching, amount: 19501 }, parsed.event) ||
      matchesVerifiedAfricaTransaction({ ...matching, currency: "TZS" }, parsed.event) ||
      matchesVerifiedAfricaTransaction({ ...matching, status: "failed" }, parsed.event)) {
    throw new Error("Provider status, amount, currency, and reference must match the signed event.");
  }

  for (const invalid of [
    raw.replace("AF-OBP-0123456789ABCDEF0123456789ABCDEF", "AF-OBP-short"),
    raw.replace('"status":"success"', '"status":"failed"'),
    raw.replace('"amount":19500', '"amount":0'),
    raw.replace('"currency":"KES"', '"currency":"KESC"'),
    "{",
  ]) {
    if (parseAfricaWebhook(invalid).kind !== "invalid") {
      throw new Error("Malformed collection event was accepted.");
    }
  }
  if (parseAfricaWebhook(JSON.stringify({ event: "test.ping" })).kind !== "ping" ||
      parseAfricaWebhook(JSON.stringify({ event: "payout.success" })).kind !== "unsupported") {
    throw new Error("Ping and unsupported events must be classified distinctly.");
  }
});
