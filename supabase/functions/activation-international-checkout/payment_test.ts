import {
  isSecureHostedCheckoutUrl,
  matchesConfiguredTransaction,
  normalizeProviderStatus,
  parseGlobalWebhook,
  verifyWebhookSignature,
} from "./payment.ts";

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
  return Array.from(signature, (byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

Deno.test("hosted card URLs must use HTTPS and a configured provider host", () => {
  const hosts = ["checkout.obpay.online"];
  if (
    !isSecureHostedCheckoutUrl(
      "https://checkout.obpay.online/session/123",
      hosts,
    ) ||
    isSecureHostedCheckoutUrl(
      "http://checkout.obpay.online/session/123",
      hosts,
    ) ||
    isSecureHostedCheckoutUrl("https://evil.example/session/123", hosts) ||
    isSecureHostedCheckoutUrl(
      "https://checkout.obpay.online.evil.example/session/123",
      hosts,
    ) ||
    isSecureHostedCheckoutUrl(
      "https://user:pass@checkout.obpay.online/session/123",
      hosts,
    )
  ) {
    throw new Error("Unconfigured or unsafe hosted-checkout URL was accepted.");
  }
});

Deno.test("transaction verification requires matching method, reference, amount, currency and status", () => {
  const expected = {
    reference: "GL-OBP-0123456789ABCDEF0123456789ABCDEF",
    amount: 125.5,
    currency: "KES",
    paymentMethod: "card" as const,
  };
  const valid = {
    reference: expected.reference,
    amount: expected.amount,
    currency: expected.currency,
    payment_method: "card",
    type: "collection",
    status: "successful",
    transaction_id: "txn-123",
  };
  if (
    !matchesConfiguredTransaction(valid, expected) ||
    matchesConfiguredTransaction({ ...valid, amount: 125 }, expected) ||
    matchesConfiguredTransaction({ ...valid, currency: "TZS" }, expected) ||
    matchesConfiguredTransaction({ ...valid, reference: "other" }, expected) ||
    matchesConfiguredTransaction(
      { ...valid, payment_method: "mobile_money" },
      expected,
    ) ||
    matchesConfiguredTransaction(
      { ...valid, payment_method: "crypto" },
      expected,
    ) ||
    matchesConfiguredTransaction({ ...valid, status: "success" }, expected) ||
    matchesConfiguredTransaction({ ...valid, type: "payout" }, expected)
  ) {
    throw new Error(
      "A mismatched or non-successful provider transaction was accepted.",
    );
  }
  if (
    normalizeProviderStatus("mobile_money", "cancelled") !== "failed" ||
    normalizeProviderStatus("card", "cancelled") !== "failed"
  ) {
    throw new Error(
      "Provider cancellations must become terminal failures, never activations.",
    );
  }
});

Deno.test("card webhook processing requires a configured event and valid raw-body signature", async () => {
  const rawBody = JSON.stringify({
    event: "card.collection.success",
    data: {
      reference: "GL-OBP-0123456789ABCDEF0123456789ABCDEF",
      transaction_id: "txn-123",
      type: "collection",
      payment_method: "card",
      status: "successful",
      amount: 125.5,
      currency: "KES",
    },
  });
  const signature = await sign(rawBody, "webhook-secret");
  if (
    !await verifyWebhookSignature(rawBody, signature, "webhook-secret") ||
    await verifyWebhookSignature(
      rawBody.replace("125.5", "1"),
      signature,
      "webhook-secret",
    ) ||
    parseGlobalWebhook(rawBody, []).kind !== "unsupported"
  ) {
    throw new Error(
      "Signature verification or fail-closed event handling failed.",
    );
  }
  const parsed = parseGlobalWebhook(rawBody, ["card.collection.success"]);
  if (
    parsed.kind !== "collection" || parsed.payment.paymentMethod !== "card" ||
    parsed.payment.status !== "successful"
  ) {
    throw new Error(
      "A correctly signed and configured card event was not parsed.",
    );
  }
  const malformed = rawBody.replace(
    '"payment_method":"card"',
    '"payment_method":"bank_transfer"',
  );
  const crypto = rawBody.replace(
    '"payment_method":"card"',
    '"payment_method":"crypto"',
  );
  if (
    parseGlobalWebhook(malformed, ["card.collection.success"]).kind !==
      "invalid" ||
    parseGlobalWebhook(crypto, ["card.collection.success"]).kind !== "invalid"
  ) {
    throw new Error("An unsupported payment method was accepted.");
  }
});
