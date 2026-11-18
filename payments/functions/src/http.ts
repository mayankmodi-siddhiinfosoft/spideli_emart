import { GatewayError, Http } from './types';

/** fetch with a time limit: a provider that hangs never holds a payment. */
export const timedFetch =
  (timeoutMs = 20000): Http =>
  async (url, init) => {
    try {
      return await fetch(url, { ...init, signal: AbortSignal.timeout(timeoutMs) });
    } catch (e) {
      throw new GatewayError('gateway_unreachable', (e as Error).message);
    }
  };

/** The JSON body of [res], or null when it has none or is not JSON. */
export async function jsonOf(res: Response): Promise<Record<string, unknown> | null> {
  const text = await res.text();
  if (!text) return null;
  try {
    const v = JSON.parse(text);
    return v && typeof v === 'object' ? (v as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

export const str = (v: unknown): string | undefined => (typeof v === 'string' && v.trim() ? v.trim() : typeof v === 'number' && Number.isFinite(v) ? String(v) : undefined);

export const num = (v: unknown): number | undefined => {
  const n = typeof v === 'number' ? v : typeof v === 'string' && v.trim() ? Number(v) : NaN;
  return Number.isFinite(n) ? n : undefined;
};

/** A short, safe message from a provider's error body. */
export const providerMessage = (body: Record<string, unknown> | null): string | undefined =>
  str(body?.message) ?? str(body?.error) ?? str((body?.errors as Record<string, unknown> | undefined)?.code);
