import { createHash } from 'node:crypto';
import { sameText } from '../seal';
import { jsonOf, num, providerMessage, str } from '../http';
import { Adapter, GatewayError, Http, ProviderStatus, StartInput, StartResult } from '../types';

/**
 * My-CoolPay (Cameroon, XAF). Official API docs:
 * https://documenter.getpostman.com/view/17178321/UV5ZCx8f
 *
 * - Paylink (hosted checkout): POST https://my-coolpay.com/api/{public_key}/paylink
 * - Status: GET https://my-coolpay.com/api/{public_key}/checkStatus/{transaction_ref}
 * - Callback: POST to the application's callback URL (set in the merchant
 *   area, not per request), signed md5(transaction_ref + transaction_type +
 *   transaction_amount + transaction_currency + transaction_operator +
 *   private_key). Sent once, never retried: the app's status checks are the
 *   fallback.
 * The return (success / cancel / failure) URLs are also set per application.
 */
export interface MyCoolPayConfig {
  publicKey: string;
  privateKey: string;
  /** Defaults to https://my-coolpay.com/api. */
  baseUrl?: string;
}

const base = (c: MyCoolPayConfig) => `${(c.baseUrl ?? 'https://my-coolpay.com/api').replace(/\/+$/, '')}/${encodeURIComponent(c.publicKey)}`;

/** A Cameroon mobile number as My-CoolPay takes it (9 digits, 6...), or undefined. */
export function cameroonPhone(phone?: string): string | undefined {
  const digits = (phone ?? '').replace(/[^\d+]/g, '');
  const m = /^(?:(?:\+|00)?237)?(6[5789]\d{7})$/.exec(digits);
  return m ? m[1] : undefined;
}

export function mapStatus(s: string | undefined): ProviderStatus['status'] {
  switch ((s ?? '').toUpperCase()) {
    case 'SUCCESS':
      return 'paid';
    case 'FAILED':
      return 'failed';
    case 'CANCELED':
    case 'CANCELLED':
      return 'cancelled';
    default:
      // PENDING, CREATED (older docs), or anything new: not settled yet.
      return 'pending';
  }
}

export const myCoolPay: Adapter<MyCoolPayConfig> = {
  async start(c: MyCoolPayConfig, i: StartInput, http: Http): Promise<StartResult> {
    // Our id rides along in the query string: My-CoolPay adds it to the
    // return URL (documented passthrough, 255 characters at most).
    const url = `${base(c)}/paylink?pid=${encodeURIComponent(i.paymentId)}`;
    const body: Record<string, unknown> = {
      transaction_amount: i.amount,
      transaction_currency: i.currency,
      transaction_reason: i.reason.slice(0, 255),
      app_transaction_ref: i.paymentId,
      customer_lang: i.lang,
    };
    if (i.customer.name) body.customer_name = i.customer.name.slice(0, 100);
    if (i.customer.email) body.customer_email = i.customer.email;
    const phone = cameroonPhone(i.customer.phone);
    if (phone) body.customer_phone_number = phone;
    const res = await http(url, { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json' }, body: JSON.stringify(body) });
    const json = await jsonOf(res);
    const ref = str(json?.transaction_ref);
    const pay = str(json?.payment_url);
    if (!res.ok || json?.status !== 'success' || !ref || !pay) {
      throw new GatewayError('gateway_refused', providerMessage(json) ?? `HTTP ${res.status}`);
    }
    return { providerRef: ref, checkoutUrl: pay };
  },

  async status(c: MyCoolPayConfig, providerRef: string, http: Http): Promise<ProviderStatus> {
    const res = await http(`${base(c)}/checkStatus/${encodeURIComponent(providerRef)}`, { method: 'GET', headers: { Accept: 'application/json' } });
    const json = await jsonOf(res);
    if (!res.ok || !json) throw new GatewayError('gateway_status_failed', providerMessage(json) ?? `HTTP ${res.status}`);
    const word = str(json.transaction_status) ?? 'PENDING';
    return { status: mapStatus(word), providerStatus: word, amount: num(json.transaction_amount), currency: str(json.transaction_currency) };
  },
};

/** "100" for 100 and 100.0, as the signature wants ("without non significant zeros"). */
export const plainNumber = (v: unknown): string => {
  const n = num(v);
  return n === undefined ? String(v ?? '') : String(n);
};

/** The documented callback signature. */
export function callbackSignature(p: Record<string, unknown>, privateKey: string): string {
  const parts = [str(p.transaction_ref) ?? '', str(p.transaction_type) ?? '', plainNumber(p.transaction_amount), str(p.transaction_currency) ?? '', str(p.transaction_operator) ?? '', privateKey];
  return createHash('md5').update(parts.join(''), 'utf8').digest('hex');
}

/**
 * Whether [p] is a genuine My-CoolPay callback for this application: the
 * `application` field is our public key and the md5 signature matches. (The
 * docs also name a source IP; behind Google's front end the address is not
 * a safe check, so the signature plus a status re-read decide.)
 */
export function verifyCallback(p: Record<string, unknown>, c: MyCoolPayConfig): boolean {
  if (str(p.application) !== c.publicKey) return false;
  return sameText((str(p.signature) ?? '').toLowerCase(), callbackSignature(p, c.privateKey));
}
