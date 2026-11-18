import { createHmac } from 'node:crypto';
import { sameText } from '../seal';
import { jsonOf, num, providerMessage, str } from '../http';
import { Adapter, GatewayError, Http, ProviderStatus, StartInput, StartResult } from '../types';

/**
 * Sebpay (one API, one key pair per account: SPIDELI for Cameroon in XAF,
 * AFRILIGHT GUINEE for Guinea in GNF). Official docs (v2):
 * https://new.sebpay.bj/fr/docs
 *
 * - Hosted checkout ("l'integration recommandee"): POST {base}/checkout/sessions
 * - Status: GET {base}/checkout/sessions/{id_or_reference}; "Seul approved
 *   signifie paye", and the read re-checks with the operator.
 * - Webhook: POST JSON to callback_url on a final status, header
 *   X-SebPay-Signature = hex HMAC-SHA256 of the raw body with the secret key.
 *
 * The docs name two live hosts; only newapi.sebpay.bj resolves (16 Nov
 * 2026), so it is the default and `baseUrl` overrides it.
 */
export interface SebpayKeys {
  publicKey: string;
  secretKey: string;
  baseUrl?: string;
}

export interface SebpayConfig extends SebpayKeys {
  /** Test keys and server, used when the gateway's settings say isSandbox. */
  sandbox?: SebpayKeys;
}

const LIVE = 'https://newapi.sebpay.bj/api/v1';
const SANDBOX = 'https://api.sandbox.sebpay.bj/api/v1';

/** The keys and server for [sandbox] mode. */
export function sebpayKeys(c: SebpayConfig, sandbox: boolean): Required<SebpayKeys> {
  if (sandbox) {
    if (!c.sandbox?.publicKey || !c.sandbox?.secretKey) throw new GatewayError('gateway_not_configured', 'sandbox keys missing');
    return { publicKey: c.sandbox.publicKey, secretKey: c.sandbox.secretKey, baseUrl: (c.sandbox.baseUrl ?? SANDBOX).replace(/\/+$/, '') };
  }
  return { publicKey: c.publicKey, secretKey: c.secretKey, baseUrl: (c.baseUrl ?? LIVE).replace(/\/+$/, '') };
}

const headers = (k: Required<SebpayKeys>) => ({ 'X-Public-Key': k.publicKey, 'X-Secret-Key': k.secretKey, 'Content-Type': 'application/json', Accept: 'application/json' });

/**
 * An international number without the +, as Sebpay wants it, or undefined.
 * A local number (no country code) gets [callingCode] in front.
 */
export function internationalPhone(phone?: string, callingCode?: string): string | undefined {
  const raw = (phone ?? '').trim();
  let digits = raw.replace(/[^\d]/g, '');
  const international = raw.startsWith('+') || digits.startsWith('00');
  digits = digits.replace(/^00/, '');
  if (!international && callingCode && !digits.startsWith(callingCode) && digits.length >= 8 && digits.length <= 9) digits = `${callingCode}${digits}`;
  return digits.length >= 10 && digits.length <= 15 ? digits : undefined;
}

/** A checkout session's state, in our words. */
export function mapSession(status: string | undefined, transactionStatus: string | undefined): ProviderStatus['status'] {
  if ((transactionStatus ?? '').toLowerCase() === 'approved') return 'paid';
  switch ((status ?? '').toLowerCase()) {
    case 'expired':
      return 'expired';
    case 'canceled':
    case 'cancelled':
      return 'cancelled';
    case 'completed':
      // Completed with the transaction still pending: the operator has not
      // answered yet (the read re-checks it). Rejected: not paid.
      return (transactionStatus ?? '').toLowerCase() === 'rejected' ? 'failed' : 'pending';
    default:
      // open: a rejected attempt does not close the session, the customer
      // may try again on the same page.
      return 'pending';
  }
}

/** The adapter for one Sebpay account; [sandbox] picks the test keys. */
export const sebpay = (sandbox: boolean): Adapter<SebpayConfig> => ({
  async start(c: SebpayConfig, i: StartInput, http: Http): Promise<StartResult> {
    const k = sebpayKeys(c, sandbox);
    const body: Record<string, unknown> = {
      amount: i.amount,
      currency: i.currency,
      redirect_url: `${i.returnUrl}?pid=${encodeURIComponent(i.paymentId)}`,
      external_reference: i.paymentId,
      callback_url: i.callbackUrl,
      metadata: { paymentId: i.paymentId },
    };
    if (i.customer.name) body.customer_name = i.customer.name.slice(0, 100);
    if (i.customer.email) body.customer_email = i.customer.email;
    const phone = internationalPhone(i.customer.phone, i.callingCode);
    if (phone) body.customer_phone = phone;
    const res = await http(`${k.baseUrl}/checkout/sessions`, { method: 'POST', headers: headers(k), body: JSON.stringify(body) });
    const json = await jsonOf(res);
    const data = (json?.data ?? null) as Record<string, unknown> | null;
    const id = str(data?.id);
    const url = str(data?.checkout_url);
    if (!res.ok || json?.success !== true || !id || !url) {
      throw new GatewayError('gateway_refused', providerMessage(json) ?? `HTTP ${res.status}`);
    }
    return { providerRef: id, checkoutUrl: url };
  },

  async status(c: SebpayConfig, providerRef: string, http: Http): Promise<ProviderStatus> {
    const k = sebpayKeys(c, sandbox);
    const res = await http(`${k.baseUrl}/checkout/sessions/${encodeURIComponent(providerRef)}`, { method: 'GET', headers: headers(k) });
    const json = await jsonOf(res);
    const data = (json?.data ?? null) as Record<string, unknown> | null;
    if (!res.ok || json?.success !== true || !data) throw new GatewayError('gateway_status_failed', providerMessage(json) ?? `HTTP ${res.status}`);
    const session = str(data.status);
    const transaction = str(data.transaction_status);
    return {
      status: mapSession(session, transaction),
      providerStatus: [session, transaction].filter(Boolean).join('/') || 'open',
      amount: num(data.amount),
      currency: str(data.currency),
    };
  },
});

/**
 * Whether a webhook is from this account: signed with its live secret key or,
 * when one is set, its sandbox key. Each payment is then read in the mode it
 * was made in, whatever the settings say today.
 */
export function verifyAnyKey(rawBody: Buffer, signature: string | undefined, c: SebpayConfig): boolean {
  const keys = [c.secretKey, c.sandbox?.secretKey].filter((k): k is string => !!k);
  return keys.some((k) => verifySignature(rawBody, signature, k));
}

/** Whether [signature] is the HMAC-SHA256 of the raw body with [secretKey]. */
export function verifySignature(rawBody: Buffer, signature: string | undefined, secretKey: string): boolean {
  const given = (signature ?? '').trim().toLowerCase().replace(/^sha256=/, '');
  return sameText(given, createHmac('sha256', secretKey).update(rawBody).digest('hex'));
}
