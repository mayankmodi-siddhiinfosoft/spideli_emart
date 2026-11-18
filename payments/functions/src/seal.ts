import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

/**
 * Integrity and secrecy for what this codebase keeps in Firestore.
 *
 * The project's live rules are not in this repository, and an anonymous
 * read of a collection that has no rule answered 404 (allowed) on 16 Nov
 * 2026. So nothing written here may count on the rules:
 * - payment records carry an HMAC of every field the server decides; a
 *   record whose seal does not match is never read as paid;
 * - the MyPVIT secret key cached between calls is encrypted.
 */

/** A stable text form of [v]: keys sorted, so the seal does not depend on order. */
export function canonical(v: unknown): string {
  if (v === null || v === undefined) return 'null';
  if (Array.isArray(v)) return `[${v.map(canonical).join(',')}]`;
  if (typeof v === 'object') {
    const o = v as Record<string, unknown>;
    return `{${Object.keys(o)
      .filter((k) => o[k] !== undefined)
      .sort()
      .map((k) => `${JSON.stringify(k)}:${canonical(o[k])}`)
      .join(',')}}`;
  }
  return JSON.stringify(v);
}

export const sealOf = (key: string, fields: object): string => createHmac('sha256', key).update(canonical(fields)).digest('hex');

export function sealMatches(key: string, fields: object, seal: unknown): boolean {
  return typeof seal === 'string' && sameText(seal, sealOf(key, fields));
}

/**
 * Whether [given] equals [want], in constant time. Compares bytes (a text
 * with non-ASCII characters has more bytes than characters), so a forged
 * value of any shape is a plain no, never an error.
 */
export function sameText(given: string, want: string): boolean {
  const a = Buffer.from(given, 'utf8');
  const b = Buffer.from(want, 'utf8');
  return a.length === b.length && timingSafeEqual(a, b);
}

/** A 32-byte key from any text secret. */
const keyFrom = (secret: string) => createHash('sha256').update(`spideli-payments:${secret}`).digest();

export function encrypt(secret: string, plain: string): { iv: string; data: string; tag: string } {
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', keyFrom(secret), iv);
  const data = Buffer.concat([c.update(plain, 'utf8'), c.final()]);
  return { iv: iv.toString('base64'), data: data.toString('base64'), tag: c.getAuthTag().toString('base64') };
}

/** The plain text, or null when [box] was not made with [secret] or was altered. */
export function decrypt(secret: string, box: { iv?: unknown; data?: unknown; tag?: unknown }): string | null {
  try {
    if (typeof box.iv !== 'string' || typeof box.data !== 'string' || typeof box.tag !== 'string') return null;
    const d = createDecipheriv('aes-256-gcm', keyFrom(secret), Buffer.from(box.iv, 'base64'));
    d.setAuthTag(Buffer.from(box.tag, 'base64'));
    return Buffer.concat([d.update(Buffer.from(box.data, 'base64')), d.final()]).toString('utf8');
  } catch {
    return null;
  }
}
