/** The bytes of standard base64 text. */
export function fromBase64(text: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(atob(text), (character) => character.charCodeAt(0));
}

/** `data` in standard base64. */
export function toBase64(data: Uint8Array): string {
  return btoa(String.fromCharCode(...data));
}

/** `data`, or a text's UTF-8 bytes, in unpadded base64url (RFC 4648, section 5), as JWTs write them. */
export function toBase64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return toBase64(bytes).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}
