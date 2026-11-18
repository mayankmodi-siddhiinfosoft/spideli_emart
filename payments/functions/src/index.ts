/**
 * Spideli hosted payment gateways: codebase "payments" (see ../firebase.json).
 *
 * Deploy ONLY with `firebase deploy --only functions:payments` from the
 * payments/ folder: the project's other functions (deleteUser, the dispatch
 * functions) come from the backend team's own codebase and must never be
 * offered for deletion. Every name here starts with "pay" so it cannot clash
 * with theirs.
 *
 * Flow (every app, every service):
 *   1. payStart (callable): checks the gateway is on for the payment's region
 *      and country, records the payment (gateway_payments/{id}, sealed), asks
 *      the provider for a checkout page, returns its URL.
 *   2. The app opens the page in a WebView; the provider sends the customer
 *      back to payReturn, which the app watches for.
 *   3. payHook* (HTTPS): the provider's callback, checked (signature where the
 *      provider signs) and confirmed by a status read before anything is paid.
 *   4. payStatus (callable): the app asks until the payment is settled; when
 *      no callback came yet, it reads the status from the provider itself.
 */
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions';
import { CallableRequest, HttpsError, onCall, onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { callbackAck, myPvit } from './gateways/mypvit';
import { myCoolPay, verifyCallback as verifyMyCoolPay } from './gateways/mycoolpay';
import { allSecrets, GATEWAYS, isGatewayId, myCoolPayConfig, myPvitConfig, sealKey, sebpayConfig, secrets } from './gateways/registry';
import { sebpay, verifyAnyKey as verifySebpay } from './gateways/sebpay';
import { str, timedFetch } from './http';
import { PaymentFlow, READ_GAP_MS as FLOW_READ_GAP_MS, SETTLED as FLOW_SETTLED } from './flow';
import { createPayment, markAbandoned, markFailedToStart, markStarted, newPaymentId, PaymentRecord, Purpose, readPayment, StoredPvitSecret } from './store';
import { Adapter, GatewayError, GatewayId, Http, PaymentStatus, StartInput } from './types';

initializeApp();
const db = getFirestore();
const http: Http = timedFetch(20000);

const REGION = 'us-central1';
const PROJECT = process.env.GCLOUD_PROJECT ?? process.env.GCP_PROJECT ?? 'spideli-870b0';
export const functionUrl = (name: string) => `https://${REGION}-${PROJECT}.cloudfunctions.net/${name}`;
const RETURN_URL = functionUrl('payReturn');

/** The provider calls a hook makes, with their retries, fit in this (MyPVIT's ack must still be sent). */
const HOOK_TIMEOUT_S = 120;

/** The settings document the admin panel writes (public: no keys). */
interface GatewaySettings {
  enabled: boolean;
  sandbox: boolean;
  regionIds: string[];
  country: string;
}

async function settingsOf(gateway: GatewayId): Promise<GatewaySettings> {
  const info = GATEWAYS[gateway];
  const d = (await db.collection('settings').doc(info.settingsDoc).get()).data() ?? {};
  const on = d.enable ?? d.isEnabled ?? d.isEnable;
  return {
    enabled: on === true || on === 'true',
    sandbox: d.isSandbox === true || d.isSandbox === 'true',
    regionIds: Array.isArray(d.regionIds) ? d.regionIds.filter((x: unknown): x is string => typeof x === 'string' && !!x) : [],
    country: (typeof d.countryCode === 'string' && d.countryCode.trim() ? d.countryCode : info.country).trim().toUpperCase(),
  };
}

/**
 * The adapter and its config for [gateway] in the given mode. A payment is
 * always read in the mode it was made in (its record's env), whatever the
 * settings say now.
 */
function adapterOf(gateway: GatewayId, sandbox: boolean) {
  switch (gateway) {
    case 'myCoolPay':
      return { config: myCoolPayConfig(), adapter: myCoolPay };
    case 'myPvit': {
      const config = myPvitConfig();
      return { config, adapter: myPvit(new StoredPvitSecret(db, config, http, sealKey())) };
    }
    case 'sebpayCm':
    case 'sebpayGn':
      return { config: sebpayConfig(gateway), adapter: sebpay(sandbox) };
  }
}

const flow = new PaymentFlow({
  db,
  http,
  sealKey: () => sealKey(),
  adapterOf: (gateway, sandbox) => adapterOf(gateway, sandbox) as { config: unknown; adapter: Adapter<unknown> },
  warn: (message, data) => logger.warn(message, data),
});
const { SETTLED, READ_GAP_MS } = { SETTLED: FLOW_SETTLED, READ_GAP_MS: FLOW_READ_GAP_MS };

/** Runs [fn], turning gateway failures into errors the app can read. */
async function guarded<T>(what: string, fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    if (e instanceof HttpsError) throw e;
    if (e instanceof GatewayError) {
      logger.warn(what, { reason: e.reason, detail: e.detail });
      throw new HttpsError(e.reason === 'gateway_not_configured' ? 'failed-precondition' : 'unavailable', e.reason, { reason: e.reason, detail: e.detail?.slice(0, 200) });
    }
    logger.error(what, e);
    throw new HttpsError('internal', 'payment_error', { reason: 'payment_error' });
  }
}

const text = (v: unknown, max: number): string | undefined => {
  const s = str(v);
  return s ? s.slice(0, max) : undefined;
};

function purposeOf(v: unknown): Purpose {
  const p = (v ?? {}) as Record<string, unknown>;
  const kind = str(p.kind);
  if (!kind || !/^[a-z_]{2,30}$/.test(kind)) throw new HttpsError('invalid-argument', 'bad_purpose', { reason: 'bad_purpose' });
  const refId = text(p.refId, 128);
  return refId ? { kind, refId } : { kind };
}

/**
 * payStart({gateway, amount, currency, regionId, purpose: {kind, refId?},
 *   reason?, lang?, customer?: {name, phone, email}})
 *   -> {paymentId, checkoutUrl, returnUrl}
 */
export const payStart = onCall({ region: REGION, secrets: allSecrets, timeoutSeconds: 60 }, (req: CallableRequest) =>
  guarded('payStart', async () => {
    const uid = req.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'sign_in', { reason: 'sign_in' });
    const d = (req.data ?? {}) as Record<string, unknown>;
    if (!isGatewayId(d.gateway)) throw new HttpsError('invalid-argument', 'bad_gateway', { reason: 'bad_gateway' });
    const gateway = d.gateway;
    const info = GATEWAYS[gateway];
    const amount = typeof d.amount === 'number' ? d.amount : Number(d.amount);
    // XAF and GNF have no minor unit: whole amounts only.
    if (!Number.isInteger(amount) || amount <= 0 || amount > 100_000_000) throw new HttpsError('invalid-argument', 'bad_amount', { reason: 'bad_amount' });
    const currency = (str(d.currency) ?? '').toUpperCase();
    if (currency !== info.currency) throw new HttpsError('invalid-argument', 'bad_currency', { reason: 'bad_currency', expected: info.currency });
    const regionId = str(d.regionId);
    if (!regionId) throw new HttpsError('invalid-argument', 'region_unknown', { reason: 'region_unknown' });

    const settings = await settingsOf(gateway);
    if (!settings.enabled) throw new HttpsError('failed-precondition', 'gateway_off', { reason: 'gateway_off' });
    if (settings.regionIds.length && !settings.regionIds.includes(regionId)) throw new HttpsError('failed-precondition', 'gateway_not_in_region', { reason: 'gateway_not_in_region' });
    const region = (await db.collection('regions').doc(regionId).get()).data();
    const country = (str(region?.countryCode) ?? '').toUpperCase();
    if (!region || country !== settings.country) throw new HttpsError('failed-precondition', 'gateway_not_in_region', { reason: 'gateway_not_in_region' });

    const purpose = purposeOf(d.purpose);
    const key = sealKey();
    const { config, adapter } = adapterOf(gateway, settings.sandbox);
    const id = newPaymentId(db);
    await createPayment(db, id, key, { uid, gateway, amount, currency, purpose, regionId, env: settings.sandbox ? 'test' : 'live' });
    const customer = (d.customer ?? {}) as Record<string, unknown>;
    const input: StartInput = {
      paymentId: id,
      amount,
      currency,
      reason: text(d.reason, 255) ?? `Spideli ${purpose.kind}`,
      lang: d.lang === 'en' ? 'en' : 'fr',
      customer: { name: text(customer.name, 100), phone: text(customer.phone, 30), email: text(customer.email, 120) },
      callingCode: info.callingCode,
      returnUrl: RETURN_URL,
      callbackUrl: functionUrl(info.hookName),
    };
    try {
      const r = await adapter.start(config as never, input, http);
      await markStarted(db, id, key, r.providerRef, r.checkoutUrl);
      logger.info('payStart', { id, gateway, amount, currency, kind: purpose.kind });
      return { paymentId: id, checkoutUrl: r.checkoutUrl, returnUrl: RETURN_URL };
    } catch (e) {
      await markFailedToStart(db, id, key, (e as Error).message ?? 'start failed').catch(() => undefined);
      throw e;
    }
  }),
);

/** What the app is told about a payment. */
const view = (r: PaymentRecord) => ({
  paymentId: r.id,
  gateway: r.gateway,
  status: (r.sealed ? r.status : 'failed') as PaymentStatus,
  amount: r.amount,
  currency: r.currency,
  paidAmount: r.paidAmount,
  ...(r.sealed ? {} : { reason: 'unverified' }),
});

/**
 * payStatus({paymentId, abandon?}) -> {paymentId, gateway, status, amount, currency, paidAmount}
 * status: pending | paid | failed | cancelled | expired | mismatch (paid for less: not paid).
 */
export const payStatus = onCall({ region: REGION, secrets: allSecrets, timeoutSeconds: 60 }, (req: CallableRequest) =>
  guarded('payStatus', async () => {
    const uid = req.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'sign_in', { reason: 'sign_in' });
    const d = (req.data ?? {}) as Record<string, unknown>;
    const id = str(d.paymentId);
    if (!id || !/^[A-Za-z0-9]{10,40}$/.test(id)) throw new HttpsError('invalid-argument', 'bad_payment', { reason: 'bad_payment' });
    let rec = await readPayment(db, id, sealKey());
    if (!rec || rec.uid !== uid) throw new HttpsError('not-found', 'payment_not_found', { reason: 'payment_not_found' });
    if (!SETTLED.includes(rec.status) && rec.sealed && flow.sinceRead(rec) > READ_GAP_MS) {
      try {
        rec = await flow.refresh(rec);
      } catch (e) {
        // The provider did not answer: the record as it stands.
        logger.warn('payStatus refresh', { id, error: (e as Error).message });
      }
    }
    if (d.abandon === true && !SETTLED.includes(rec.status)) await markAbandoned(db, id).catch(() => undefined);
    return view(rec);
  }),
);

/** The page the providers send the customer back to. The app closes it before it loads. */
export const payReturn = onRequest({ region: REGION }, (_req, res) => {
  res.set('Cache-Control', 'no-store');
  res
    .status(200)
    .type('html')
    .send(
      '<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Spideli</title></head>' +
        '<body style="font-family:sans-serif;text-align:center;padding:48px 16px"><h2>Spideli</h2>' +
        '<p>Paiement terminé. Vous pouvez revenir à l\'application.</p><p>Payment finished. You can go back to the app.</p></body></html>',
    );
});

/**
 * My-CoolPay callback: signed (md5 with the private key), sent once. The
 * signature does not cover the status or our reference, so only the
 * provider's status read for the signed transaction_ref counts; when that
 * read keeps failing, nothing is applied and paySweep reads it later.
 */
export const payHookMycoolpay = onRequest({ region: REGION, secrets: [secrets.myCoolPay, secrets.seal], timeoutSeconds: HOOK_TIMEOUT_S }, async (req, res) => {
  try {
    if (req.method !== 'POST') {
      res.status(405).send('KO');
      return;
    }
    const p = (typeof req.body === 'object' && req.body ? req.body : {}) as Record<string, unknown>;
    const config = myCoolPayConfig();
    if (!verifyMyCoolPay(p, config)) {
      logger.warn('payHookMycoolpay: bad signature');
      res.status(403).send('KO');
      return;
    }
    const id = str(p.app_transaction_ref);
    const ref = str(p.transaction_ref);
    let rec: PaymentRecord | null = null;
    try {
      rec = await flow.confirm('myCoolPay', id, ref, 3);
    } catch (e) {
      logger.warn('payHookMycoolpay status read', { id, error: (e as Error).message });
    }
    logger.info('payHookMycoolpay', { id, status: rec?.status });
    res.status(200).send('OK');
  } catch (e) {
    logger.error('payHookMycoolpay', e);
    res.status(500).send('KO');
  }
});

/** MyPVIT callback: unsigned, so only PVit's own status read counts. The ack is mandatory. */
export const payHookMypvit = onRequest({ region: REGION, secrets: [secrets.myPvit, secrets.seal], timeoutSeconds: HOOK_TIMEOUT_S }, async (req, res) => {
  const p = (typeof req.body === 'object' && req.body ? req.body : {}) as Record<string, unknown>;
  try {
    if (req.method === 'POST') {
      const rec = await flow.confirm('myPvit', str(p.merchantReferenceId), str(p.transactionId), 2);
      logger.info('payHookMypvit', { id: str(p.merchantReferenceId), said: str(p.status), status: rec?.status });
    }
  } catch (e) {
    logger.error('payHookMypvit', e);
  }
  res.status(200).type('application/json').send(callbackAck(p));
});

/** Sebpay webhook: HMAC-SHA256 of the raw body with the account's secret key. */
const sebpayHook = (gateway: 'sebpayCm' | 'sebpayGn') =>
  onRequest({ region: REGION, secrets: [secrets[gateway], secrets.seal], timeoutSeconds: HOOK_TIMEOUT_S }, async (req, res) => {
    try {
      if (req.method !== 'POST') {
        res.status(405).send('');
        return;
      }
      const config = sebpayConfig(gateway);
      // Signed over the raw bytes, never re-encoded JSON.
      const raw: Buffer | undefined = req.rawBody;
      const signature = req.get('X-SebPay-Signature') ?? undefined;
      // Live and test payments sign with their own key; each payment is then read in its own mode.
      if (!raw || !verifySebpay(raw, signature, config)) {
        logger.warn(`payHook ${gateway}: bad signature`);
        res.status(401).send('');
        return;
      }
      const p = (typeof req.body === 'object' && req.body ? req.body : {}) as Record<string, unknown>;
      const meta = (p.metadata ?? {}) as Record<string, unknown>;
      const id = str(meta.paymentId) ?? str(p.external_reference);
      const rec = await flow.confirm(gateway, id, str(p.checkout_session_id), 2);
      logger.info(`payHook ${gateway}`, { id, said: str(p.status), status: rec?.status });
      res.status(200).send('ok');
    } catch (e) {
      // Not read: a non-2xx answer makes Sebpay send it again (30 s, then 2 min).
      logger.error(`payHook ${gateway}`, e);
      res.status(503).send('');
    }
  });

export const payHookSebpayCm = sebpayHook('sebpayCm');
export const payHookSebpayGn = sebpayHook('sebpayGn');

/**
 * Every 10 minutes, every pending payment is read from its provider: one
 * whose callback was lost (My-CoolPay sends one, once) after the customer
 * left the page is still recognised. Payments pending for two days are
 * closed as expired (PaymentFlow.sweep).
 */
export const paySweep = onSchedule({ region: REGION, schedule: 'every 10 minutes', secrets: allSecrets, timeoutSeconds: 300 }, async () => {
  const r = await flow.sweep(240_000);
  logger.info('paySweep', r);
});
