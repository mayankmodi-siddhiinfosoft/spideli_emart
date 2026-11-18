import { jsonOf, num, providerMessage, str } from '../http';
import { Adapter, GatewayError, Http, ProviderStatus, StartInput, StartResult } from '../types';

/**
 * MyPVIT / PVit v2 (Gabon, XAF). Official docs: https://docs.mypvit.pro
 *
 * - Each API has its own "code URL", from the dashboard (APIs menu).
 * - Secret key: POST https://api.mypvit.pro/v2/{code}/renew-secret with the
 *   operation account code and the API password; it lives 3600 s and goes in
 *   the X-Secret header.
 * - Payment link (hosted checkout): POST https://api.mypvit.pro/{code}/link,
 *   with the success / failure redirection URL codes and the callback URL
 *   code registered in the dashboard.
 * - Status: GET https://api.mypvit.pro/{code}/status?transactionId=...
 * - Callback: POST JSON, unsigned; the reply must echo
 *   {"transactionId", "responseCode"}. The status read decides.
 */
export interface MyPvitConfig {
  /** Operation account code (ACC_...): the TEST account or a live one. */
  accountCode: string;
  /** The password set for the Renew Secret API. */
  password: string;
  codes: {
    /** Renew Secret API code URL. */
    secret: string;
    /** Payment link API code URL. */
    link: string;
    /** Check Status API code URL. */
    status: string;
    /** Callback URL code (the URL of payHookMypvit, registered in the dashboard). */
    callback: string;
    /** Redirection URL codes (the payReturn URL, registered twice in the dashboard). */
    successRedirect: string;
    failedRedirect: string;
  };
  /** WEB (MyPVIT page, the customer picks Airtel or Moov) unless set. */
  service?: 'WEB' | 'VISA_MASTERCARD';
  /** Who pays the PVit fee: MERCHANT unless set. */
  ownerCharge?: 'CUSTOMER' | 'MERCHANT';
  baseUrl?: string;
}

/** Where the current secret is kept between calls (memory + a shared store). */
export interface SecretSource {
  /** A secret valid for at least a minute more; renews it when needed. */
  get(forceRenewIfEqual?: string): Promise<string>;
}

const base = (c: MyPvitConfig) => (c.baseUrl ?? 'https://api.mypvit.pro').replace(/\/+$/, '');

/** Asks PVit for a new secret key: {secret, expiresInSeconds}. */
export async function renewSecret(c: MyPvitConfig, http: Http): Promise<{ secret: string; expiresIn: number }> {
  const params = new URLSearchParams({ operationAccountCode: c.accountCode, password: c.password });
  const url = `${base(c)}/v2/${encodeURIComponent(c.codes.secret)}/renew-secret`;
  // The guide posts a form body; the OpenAPI spec puts the same two fields
  // in the query string. Try the form first, then the query string.
  let res = await http(url, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' }, body: params.toString() });
  let json = await jsonOf(res);
  if (!res.ok || !str(json?.secret)) {
    res = await http(`${url}?${params.toString()}`, { method: 'POST', headers: { Accept: 'application/json' } });
    json = await jsonOf(res);
  }
  const secret = str(json?.secret);
  if (!res.ok || !secret) throw new GatewayError('gateway_auth_failed', providerMessage(json) ?? `HTTP ${res.status}`);
  return { secret, expiresIn: num(json?.expires_in) ?? 3600 };
}

export function mapStatus(s: string | undefined): ProviderStatus['status'] {
  switch ((s ?? '').toUpperCase()) {
    case 'SUCCESS':
      return 'paid';
    case 'FAILED':
      // PVit reports a customer's cancellation as FAILED too.
      return 'failed';
    default:
      // PENDING, AMBIGUOUS ("check again later"), anything new.
      return 'pending';
  }
}

/** PVit's transaction id from a checkout URL (https://checkout.mypvit.pro/PAY...). */
export const transactionIdFromUrl = (url: string): string | undefined => {
  const m = /\/([A-Za-z0-9_-]{4,})\/?(?:[?#].*)?$/.exec(url);
  return m ? m[1] : undefined;
};

/** Calls [send] with the secret; one renewal and retry when PVit refuses it. */
async function withSecret(secrets: SecretSource, send: (secret: string) => Promise<Response>): Promise<Response> {
  const first = await secrets.get();
  const res = await send(first);
  if (res.status !== 401 && res.status !== 403) return res;
  const again = await secrets.get(first);
  return again === first ? res : send(again);
}

/** The adapter, bound to where its secret lives. */
export const myPvit = (secrets: SecretSource): Adapter<MyPvitConfig> => ({
  async start(c: MyPvitConfig, i: StartInput, http: Http): Promise<StartResult> {
    // PVit: reference <= 20 characters, alphanumeric, unique. A Firestore
    // auto id is exactly that.
    if (!/^[A-Za-z0-9]{1,20}$/.test(i.paymentId)) throw new GatewayError('gateway_refused', 'reference format');
    const body: Record<string, unknown> = {
      amount: i.amount,
      reference: i.paymentId,
      service: c.service ?? 'WEB',
      transaction_type: 'PAYMENT',
      owner_charge: c.ownerCharge ?? 'MERCHANT',
      merchant_operation_account_code: c.accountCode,
      success_redirection_url_code: c.codes.successRedirect,
      failed_redirection_url_code: c.codes.failedRedirect,
      callback_url_code: c.codes.callback,
      product: 'Spideli',
    };
    const res = await withSecret(secrets, (secret) =>
      http(`${base(c)}/${encodeURIComponent(c.codes.link)}/link`, {
        method: 'POST',
        headers: { 'X-Secret': secret, 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify(body),
      }),
    );
    const json = await jsonOf(res);
    const url = str(json?.url);
    const id = str(json?.reference_id) ?? str(json?.transactionId) ?? (url ? transactionIdFromUrl(url) : undefined);
    if (!res.ok || !url || !id) throw new GatewayError('gateway_refused', providerMessage(json) ?? `HTTP ${res.status}`);
    return { providerRef: id, checkoutUrl: url };
  },

  async status(c: MyPvitConfig, providerRef: string, http: Http): Promise<ProviderStatus> {
    const q = new URLSearchParams({ transactionId: providerRef, accountOperationCode: c.accountCode, transactionOperation: 'PAYMENT' });
    const res = await withSecret(secrets, (secret) =>
      http(`${base(c)}/${encodeURIComponent(c.codes.status)}/status?${q.toString()}`, { method: 'GET', headers: { 'X-Secret': secret, Accept: 'application/json' } }),
    );
    const json = await jsonOf(res);
    // Not found yet (the customer has not paid): still pending.
    if (res.status === 404) return { status: 'pending', providerStatus: 'NOT_FOUND' };
    if (!res.ok || !json) throw new GatewayError('gateway_status_failed', providerMessage(json) ?? `HTTP ${res.status}`);
    const word = str(json.status) ?? 'PENDING';
    return { status: mapStatus(word), providerStatus: word, amount: num(json.amount), currency: 'XAF' };
  },
});

/** The acknowledgement PVit requires for every callback: our echo of its two fields. */
export const callbackAck = (p: Record<string, unknown>) => JSON.stringify({ transactionId: p.transactionId ?? null, responseCode: p.code ?? p.responseCode ?? null });
