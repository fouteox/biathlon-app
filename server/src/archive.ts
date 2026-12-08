// The IBU API's answers, kept in R2 so the app never goes empty again
// (https://developers.cloudflare.com/r2/api/workers/workers-api-reference/). An answer that can
// no longer change is read from the IBU API once, then from the archive (`isFinalAnswer`, in
// src/ibu.ts); any other is kept as last read, which `/ibu/` serves while the IBU API fails, as
// `stale-if-error` allows a cache (RFC 5861). The Cache API can't do either: it ignores
// `stale-if-error`, and each Cloudflare location evicts its entries at will
// (https://developers.cloudflare.com/workers/runtime-apis/cache/).

import { hex } from "./hex";

/** What the archive uses of its R2 bucket. */
export interface ArchiveBucket {
  head(key: string): Promise<R2Object | null>;
  get(key: string): Promise<R2ObjectBody | null>;
  put(key: string, value: ArrayBuffer, options: R2PutOptions): Promise<R2Object | null>;
}

/**
 * `bucket`, for a read that the archive mustn't stop: when R2 fails, the IBU API's answer is read
 * and served without it. A failure is logged and finds nothing.
 */
export function bestEffort(bucket: ArchiveBucket): ArchiveBucket {
  return {
    head: (key) => orNull("head", key, () => bucket.head(key)),
    get: (key) => orNull("get", key, () => bucket.get(key)),
    put: (key, value, options) => orNull("put", key, () => bucket.put(key, value, options)),
  };
}

async function orNull<T>(operation: string, key: string, run: () => Promise<T>): Promise<T | null> {
  try {
    return await run();
  } catch (error) {
    console.error(`IBU archive: ${operation} ${key} failed`, error);
    return null;
  }
}

/** The custom metadata that tells whether an archived answer can still change. */
const FINAL = "final";

/** The archive's key of a request: its endpoint and its query, sorted, like `Results?RaceId=…`. */
export function archiveKey(path: string, query: URLSearchParams): string {
  const sorted = new URLSearchParams(query);
  sorted.sort();
  return `${path}?${sorted.toString()}`;
}

/** Whether `archived` is an answer that can no longer change. */
export function isArchivedFinal(archived: R2Object | null): boolean {
  return archived?.customMetadata?.[FINAL] === "true";
}

/**
 * Archives `bytes` under `key`, final or not, unless `archived`, the answer the archive holds,
 * is the same: an unchanged answer is not written again.
 */
export async function keep(
  bucket: ArchiveBucket,
  key: string,
  bytes: ArrayBuffer,
  final: boolean,
  contentType: string,
  archived: R2Object | null,
): Promise<void> {
  const sha256 = await crypto.subtle.digest("SHA-256", bytes);
  if (archived?.customMetadata?.[FINAL] === String(final) && archived.checksums.toJSON().sha256 === hex(sha256)) {
    return;
  }
  await bucket.put(key, bytes, {
    sha256,
    httpMetadata: { contentType },
    customMetadata: { [FINAL]: String(final) },
  });
}

/** The archived answer, with its content type. */
export function archivedResponse(archived: R2ObjectBody): Response {
  const headers = new Headers();
  archived.writeHttpMetadata(headers);
  return new Response(archived.body, { headers });
}
