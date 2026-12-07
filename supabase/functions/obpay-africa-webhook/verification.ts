type CollectionStatus = "success" | "failed";

export type AfricaCollectionEvent = {
  reference: string;
  status: CollectionStatus;
  amount: number;
  currency: string;
};

export type ParsedAfricaWebhook =
  | { kind: "ping" }
  | { kind: "unsupported" }
  | { kind: "invalid" }
  | { kind: "collection"; event: AfricaCollectionEvent };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function isAfricaPaymentReference(value: unknown): value is string {
  return typeof value === "string" && /^AF-OBP-[0-9A-F]{32}$/.test(value);
}

export async function verifyAfricaWebhookSignature(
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
  for (let i = 0; i < expected.length; i++) difference |= expected[i] ^ supplied[i];
  return difference === 0;
}

export function parseAfricaWebhook(rawBody: string): ParsedAfricaWebhook {
  let payload: unknown;
  try {
    payload = JSON.parse(rawBody);
  } catch {
    return { kind: "invalid" };
  }
  if (!isRecord(payload) || typeof payload.event !== "string") return { kind: "invalid" };
  if (payload.event === "test.ping") return { kind: "ping" };
  if (payload.event !== "collection.success" && payload.event !== "collection.failed") {
    return { kind: "unsupported" };
  }

  const status: CollectionStatus = payload.event === "collection.success" ? "success" : "failed";
  const data = payload.data;
  if (!isRecord(data) ||
      !isAfricaPaymentReference(data.reference) ||
      data.type !== "collection" ||
      data.status !== status ||
      typeof data.amount !== "number" ||
      !Number.isSafeInteger(data.amount) ||
      data.amount <= 0 ||
      typeof data.currency !== "string" ||
      !/^[A-Z]{3}$/i.test(data.currency)) {
    return { kind: "invalid" };
  }

  return {
    kind: "collection",
    event: {
      reference: data.reference,
      status,
      amount: data.amount,
      currency: data.currency,
    },
  };
}

export function matchesVerifiedAfricaTransaction(
  candidate: unknown,
  event: AfricaCollectionEvent,
): boolean {
  if (!isRecord(candidate)) return false;
  const candidateAmount = Number(candidate.amount);
  return candidate.reference === event.reference &&
    candidate.type === "collection" &&
    String(candidate.status || "").toLowerCase() === event.status &&
    Number.isFinite(candidateAmount) &&
    candidateAmount === event.amount &&
    typeof candidate.currency === "string" &&
    candidate.currency.toUpperCase() === event.currency.toUpperCase();
}
