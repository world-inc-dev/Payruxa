export type GlobalPaymentMethod = "mobile_money" | "card";

export type VerifiedPayment = {
  reference: string;
  status: "successful" | "failed";
  amount: number;
  currency: string;
  paymentMethod: GlobalPaymentMethod;
  transactionId: string;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function isUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(value);
}

export function isSecureHostedCheckoutUrl(
  value: unknown,
  allowedHosts: string[],
): string | null {
  if (typeof value !== "string" || value.length > 2048) return null;
  try {
    const checkout = new URL(value);
    const host = checkout.hostname.toLowerCase();
    const allowed = allowedHosts.some((candidate) => {
      const domain = String(candidate || "").trim().toLowerCase();
      return domain.length > 0 &&
        (host === domain || host.endsWith("." + domain));
    });
    if (
      checkout.protocol !== "https:" || !host || checkout.username ||
      checkout.password ||
      (checkout.port && checkout.port !== "443") || !allowed
    ) return null;
    return checkout.href;
  } catch {
    return null;
  }
}

export function normalizeProviderStatus(
  method: GlobalPaymentMethod,
  value: unknown,
): "successful" | "failed" | "pending" {
  const status = String(value || "").trim().toLowerCase();
  if (
    status === "failed" || status === "cancelled" || status === "canceled" ||
    status === "expired"
  ) {
    return "failed";
  }
  if (method === "card") {
    return status === "successful" ? "successful" : "pending";
  }
  return status === "success" || status === "successful"
    ? "successful"
    : "pending";
}

export function matchesConfiguredTransaction(
  candidate: unknown,
  expected: {
    reference: string;
    amount: number;
    currency: string;
    paymentMethod: GlobalPaymentMethod;
  },
): VerifiedPayment | null {
  if (
    !isRecord(candidate) || candidate.reference !== expected.reference ||
    candidate.type !== "collection"
  ) {
    return null;
  }
  if (candidate.payment_method !== expected.paymentMethod) return null;
  const amount = Number(candidate.amount);
  const currency = typeof candidate.currency === "string"
    ? candidate.currency.toUpperCase()
    : "";
  const status = normalizeProviderStatus(
    expected.paymentMethod,
    candidate.status,
  );
  if (
    !Number.isFinite(amount) || amount !== expected.amount ||
    currency !== expected.currency.toUpperCase() ||
    !/^[A-Z]{3}$/.test(currency) || status === "pending"
  ) return null;
  const rawId = candidate.transaction_id ?? candidate.id ?? candidate.reference;
  const transactionId = typeof rawId === "string" || typeof rawId === "number"
    ? String(rawId)
    : "";
  if (!transactionId || transactionId.length > 200) return null;
  return {
    reference: expected.reference,
    status,
    amount,
    currency,
    paymentMethod: expected.paymentMethod,
    transactionId,
  };
}

export type ParsedGlobalWebhook =
  | { kind: "ping" }
  | { kind: "unsupported"; eventName: string }
  | { kind: "invalid" }
  | { kind: "collection"; eventName: string; payment: VerifiedPayment };

export function parseGlobalWebhook(
  rawBody: string,
  allowedEvents: string[],
): ParsedGlobalWebhook {
  let payload: unknown;
  try {
    payload = JSON.parse(rawBody);
  } catch {
    return { kind: "invalid" };
  }
  if (!isRecord(payload) || typeof payload.event !== "string") {
    return { kind: "invalid" };
  }
  if (payload.event === "test.ping") return { kind: "ping" };
  if (!allowedEvents.includes(payload.event)) {
    return { kind: "unsupported", eventName: payload.event };
  }

  const data = payload.data;
  if (
    !isRecord(data) || typeof data.reference !== "string" ||
    data.type !== "collection" ||
    (data.payment_method !== "card" &&
      data.payment_method !== "mobile_money") ||
    typeof data.amount !== "number" || !Number.isFinite(data.amount) ||
    data.amount <= 0 ||
    typeof data.currency !== "string" || !/^[A-Z]{3}$/i.test(data.currency)
  ) {
    return { kind: "invalid" };
  }
  const paymentMethod = data.payment_method as GlobalPaymentMethod;
  const status = normalizeProviderStatus(paymentMethod, data.status);
  if (status === "pending") return { kind: "invalid" };
  const transactionId = data.transaction_id ?? data.id ?? data.reference;
  if (typeof transactionId !== "string" && typeof transactionId !== "number") {
    return { kind: "invalid" };
  }
  const id = String(transactionId);
  if (!id || id.length > 200) return { kind: "invalid" };
  return {
    kind: "collection",
    eventName: payload.event,
    payment: {
      reference: data.reference,
      status,
      amount: data.amount,
      currency: data.currency.toUpperCase(),
      paymentMethod,
      transactionId: id,
    },
  };
}

export async function verifyWebhookSignature(
  rawBody: string,
  signature: string,
  secret: string,
): Promise<boolean> {
  if (!/^[0-9a-f]{64}$/i.test(signature) || !secret) return false;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const expected = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(rawBody)),
  );
  const supplied = new Uint8Array(
    signature.match(/.{2}/g)!.map((byte) => Number.parseInt(byte, 16)),
  );
  if (supplied.length !== expected.length) return false;
  let difference = 0;
  for (let i = 0; i < expected.length; i++) {
    difference |= expected[i] ^ supplied[i];
  }
  return difference === 0;
}

export function readGlobalWebhookReference(rawBody: string): string | null {
  try {
    const payload: unknown = JSON.parse(rawBody);
    if (
      !isRecord(payload) || !isRecord(payload.data) ||
      typeof payload.data.reference !== "string" ||
      payload.data.reference.length > 120
    ) {
      return null;
    }
    return payload.data.reference;
  } catch {
    return null;
  }
}
