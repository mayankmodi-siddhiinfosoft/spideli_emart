import { FieldValue, Firestore } from 'firebase-admin/firestore';
import { MyPvitConfig, renewSecret, SecretSource } from './gateways/mypvit';
import { decrypt, encrypt, sealMatches, sealOf } from './seal';
import { GatewayId, Http, PaymentStatus, ProviderStatus } from './types';

/**
 * gateway_payments/{paymentId}: one record per hosted payment, written only
 * by these functions. The app never reads it directly: it asks payStatus,
 * which trusts a record only when its seal matches (see seal.ts).
 *
 * The seal covers the record's own id and every field the server decides,
 * and the server re-seals a record only after checking the seal it has:
 * a record changed by anyone else (a status, an amount, a reference, or a
 * whole sealed record copied onto another id) is never read as paid and
 * never moved again.
 */
export const PAYMENTS = 'gateway_payments';
export const RUNTIME = 'gateway_runtime';

export interface Purpose {
  /** What is being paid: order, ride, rental, parcel, on_demand, gift_card, wallet_topup, subscription, finance, ... */
  kind: string;
  /** The order / ride / booking id when it exists already. */
  refId?: string;
}

/** The fields the server decides; the seal covers exactly these, plus the id. */
export interface SealedFields {
  uid: string;
  gateway: GatewayId;
  amount: number;
  currency: string;
  purpose: Purpose;
  regionId: string;
  env: 'live' | 'test';
  status: PaymentStatus;
  providerRef: string | null;
  paidAmount: number | null;
  createdAtMs: number;
}

export interface PaymentRecord extends SealedFields {
  id: string;
  /** False when the stored record does not match its seal. */
  sealed: boolean;
  checkoutUrl?: string;
  providerStatus?: string;
  lastCheckedAtMs?: number;
}

/** A record found changed by someone else. */
export class TamperedRecordError extends Error {
  constructor(id: string) {
    super(`payment ${id}: record does not match its seal`);
    this.name = 'TamperedRecordError';
  }
}

const fieldsOf = (r: SealedFields): SealedFields => ({
  uid: r.uid,
  gateway: r.gateway,
  amount: r.amount,
  currency: r.currency,
  purpose: { kind: r.purpose?.kind, ...(r.purpose?.refId ? { refId: r.purpose.refId } : {}) },
  regionId: r.regionId,
  env: r.env,
  status: r.status,
  providerRef: r.providerRef ?? null,
  paidAmount: r.paidAmount ?? null,
  createdAtMs: r.createdAtMs,
});

/** The seal of record [id] holding [f]. */
export const sealFor = (key: string, id: string, f: SealedFields): string => sealOf(key, { paymentId: id, ...fieldsOf(f) });

export function newPaymentId(db: Firestore): string {
  return db.collection(PAYMENTS).doc().id;
}

export async function createPayment(db: Firestore, id: string, key: string, f: Omit<SealedFields, 'status' | 'providerRef' | 'paidAmount' | 'createdAtMs'>, nowMs = Date.now()): Promise<SealedFields> {
  const fields = fieldsOf({ ...f, status: 'created', providerRef: null, paidAmount: null, createdAtMs: nowMs });
  await db.collection(PAYMENTS).doc(id).create({ ...fields, seal: sealFor(key, id, fields), createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
  return fields;
}

function recordOf(id: string, d: Record<string, unknown>, key: string): PaymentRecord {
  const fields = fieldsOf(d as unknown as SealedFields);
  let ok = false;
  try {
    ok = sealMatches(key, { paymentId: id, ...fields }, d.seal);
  } catch {
    ok = false;
  }
  return {
    ...fields,
    id,
    sealed: ok,
    checkoutUrl: typeof d.checkoutUrl === 'string' ? d.checkoutUrl : undefined,
    providerStatus: typeof d.providerStatus === 'string' ? d.providerStatus : undefined,
    lastCheckedAtMs: typeof d.lastCheckedAtMs === 'number' ? d.lastCheckedAtMs : undefined,
  };
}

export async function readPayment(db: Firestore, id: string, key: string): Promise<PaymentRecord | null> {
  const snap = await db.collection(PAYMENTS).doc(id).get();
  if (!snap.exists) return null;
  return recordOf(id, snap.data() ?? {}, key);
}

/**
 * After the provider accepted the payment: pending, with its reference and
 * page. Only a sealed record still `created` moves; anything else means the
 * record was changed meanwhile, and the start fails.
 */
export async function markStarted(db: Firestore, id: string, key: string, providerRef: string, checkoutUrl: string): Promise<void> {
  await db.runTransaction(async (t) => {
    const ref = db.collection(PAYMENTS).doc(id);
    const snap = await t.get(ref);
    if (!snap.exists) throw new Error(`payment ${id} vanished`);
    const rec = recordOf(id, snap.data() ?? {}, key);
    if (!rec.sealed || rec.status !== 'created') throw new TamperedRecordError(id);
    const fields = fieldsOf({ ...rec, status: 'pending', providerRef });
    t.update(ref, { ...fields, checkoutUrl, seal: sealFor(key, id, fields), updatedAt: FieldValue.serverTimestamp() });
  });
}

/** The provider refused to open the payment: failed (a sealed record still `created` only). */
export async function markFailedToStart(db: Firestore, id: string, key: string, error: string): Promise<void> {
  await db.runTransaction(async (t) => {
    const ref = db.collection(PAYMENTS).doc(id);
    const snap = await t.get(ref);
    if (!snap.exists) return;
    const rec = recordOf(id, snap.data() ?? {}, key);
    if (!rec.sealed || rec.status !== 'created') return;
    const fields = fieldsOf({ ...rec, status: 'failed' });
    t.update(ref, { ...fields, error: error.slice(0, 300), seal: sealFor(key, id, fields), updatedAt: FieldValue.serverTimestamp() });
  });
}

/**
 * The status a record moves to when the provider says [p]. Paid is never
 * taken back; a payment the provider calls paid for less than asked, or in
 * another currency, is `mismatch` (not paid, for the admin to look at).
 */
export function nextStatus(current: PaymentStatus, amount: number, currency: string, p: ProviderStatus): PaymentStatus {
  if (current === 'paid' || current === 'mismatch') return current;
  if (p.status === 'paid') {
    if (p.amount !== undefined && p.amount + 1e-9 < amount) return 'mismatch';
    if (p.currency !== undefined && p.currency.toUpperCase() !== currency.toUpperCase()) return 'mismatch';
    return 'paid';
  }
  // A settled answer replaces an open one; an open answer never reopens a settled one.
  if (p.status === 'pending') return current === 'created' ? 'pending' : current;
  return p.status;
}

/** Applies a provider's answer to a sealed record; returns the record after. A record with a broken seal is left alone. */
export async function applyStatus(db: Firestore, id: string, key: string, p: ProviderStatus, nowMs = Date.now()): Promise<PaymentRecord | null> {
  return db.runTransaction(async (t) => {
    const ref = db.collection(PAYMENTS).doc(id);
    const snap = await t.get(ref);
    if (!snap.exists) return null;
    const rec = recordOf(id, snap.data() ?? {}, key);
    if (!rec.sealed) return rec;
    const status = nextStatus(rec.status, rec.amount, rec.currency, p);
    const paidAmount = status !== rec.status && (status === 'paid' || status === 'mismatch') ? (p.amount ?? rec.amount) : rec.paidAmount;
    const fields = fieldsOf({ ...rec, status, paidAmount });
    t.update(ref, {
      ...fields,
      providerStatus: p.providerStatus.slice(0, 80),
      lastCheckedAtMs: nowMs,
      ...(status === 'paid' && rec.status !== 'paid' ? { paidAt: FieldValue.serverTimestamp() } : {}),
      seal: sealFor(key, id, fields),
      updatedAt: FieldValue.serverTimestamp(),
    });
    return { ...rec, ...fields, providerStatus: p.providerStatus, lastCheckedAtMs: nowMs };
  });
}

/**
 * Records that a status read starts now (not sealed: it only spaces the
 * reads), so a read that fails still counts and two reads stay apart.
 */
export async function markReading(db: Firestore, id: string, nowMs = Date.now()): Promise<void> {
  await db.collection(PAYMENTS).doc(id).update({ lastCheckedAtMs: nowMs });
}

/** Marks that the app's customer left the checkout page while it was open. */
export async function markAbandoned(db: Firestore, id: string): Promise<void> {
  await db.collection(PAYMENTS).doc(id).update({ abandonedAt: FieldValue.serverTimestamp() });
}

/** How long a MyPVIT renewal may hold the lease: longer than two provider calls (20 s each). */
const LEASE_MS = 60_000;

/**
 * The MyPVIT secret key, shared by every instance: PVit's keys live an hour
 * and a renewal may end the previous one, so one key is kept (encrypted
 * with PAY_SEAL_KEY) in gateway_runtime/mypvit_<account> and renewed under
 * a short lease.
 */
export class StoredPvitSecret implements SecretSource {
  private static memory = new Map<string, { secret: string; expiresAtMs: number }>();

  constructor(
    private readonly db: Firestore,
    private readonly config: MyPvitConfig,
    private readonly http: Http,
    /** Encrypts the stored key (PAY_SEAL_KEY). */
    private readonly boxSecret: string,
    private readonly now: () => number = Date.now,
    private readonly sleep: (ms: number) => Promise<void> = (ms) => new Promise((r) => setTimeout(r, ms)),
  ) {}

  private get docRef() {
    return this.db.collection(RUNTIME).doc(`mypvit_${this.config.accountCode.replace(/[^A-Za-z0-9_]/g, '_')}`);
  }

  private get boxKey() {
    return `${this.boxSecret}:${this.config.accountCode}`;
  }

  private fresh(e?: { secret: string; expiresAtMs: number } | null, notEqual?: string) {
    return !!e && !!e.secret && e.expiresAtMs - this.now() > 60_000 && e.secret !== notEqual;
  }

  /** A lease that runs out later than any lease this code takes was not taken by it: ignored. */
  private leaseHeld(until: unknown) {
    const u = Number(until) || 0;
    return u > this.now() && u <= this.now() + LEASE_MS;
  }

  private async stored(): Promise<{ secret: string; expiresAtMs: number } | null> {
    return this.unbox((await this.docRef.get()).data());
  }

  /** The key in a stored document, when it opens with our box key. */
  private unbox(d: Record<string, unknown> | undefined): { secret: string; expiresAtMs: number } | null {
    if (!d) return null;
    const secret = decrypt(this.boxKey, (d.box ?? {}) as Record<string, unknown>);
    // The expiry is inside the box: one written by anyone else cannot extend it.
    if (!secret) return null;
    try {
      const v = JSON.parse(secret) as { s?: unknown; e?: unknown };
      return typeof v.s === 'string' && typeof v.e === 'number' ? { secret: v.s, expiresAtMs: v.e } : null;
    } catch {
      return null;
    }
  }

  async get(forceRenewIfEqual?: string): Promise<string> {
    const key = this.config.accountCode;
    const mem = StoredPvitSecret.memory.get(key);
    if (this.fresh(mem, forceRenewIfEqual)) return mem!.secret;
    for (let attempt = 0; attempt < 20; attempt++) {
      const s = await this.stored();
      if (s && this.fresh(s, forceRenewIfEqual)) {
        StoredPvitSecret.memory.set(key, s);
        return s.secret;
      }
      // Take the renewal lease, unless another instance holds it or has
      // just stored a fresh key (checked again inside the transaction).
      const token = `${this.now()}-${Math.random().toString(36).slice(2)}`;
      const took = await this.db.runTransaction(async (t) => {
        const d = (await t.get(this.docRef)).data();
        const inside = this.unbox(d);
        if (inside && this.fresh(inside, forceRenewIfEqual)) return inside;
        if (d && this.leaseHeld(d.leaseUntilMs)) return false;
        t.set(this.docRef, { leaseUntilMs: this.now() + LEASE_MS, leaseToken: token }, { merge: true });
        return true;
      });
      if (typeof took === 'object') {
        StoredPvitSecret.memory.set(key, took);
        return took.secret;
      }
      if (!took) {
        await this.sleep(1000);
        continue;
      }
      try {
        const r = await renewSecret(this.config, this.http);
        const e = { secret: r.secret, expiresAtMs: this.now() + Math.max(120, r.expiresIn - 60) * 1000 };
        await this.docRef.set({ box: encrypt(this.boxKey, JSON.stringify({ s: e.secret, e: e.expiresAtMs })), leaseUntilMs: 0, leaseToken: null, renewedAt: FieldValue.serverTimestamp() });
        StoredPvitSecret.memory.set(key, e);
        return e.secret;
      } catch (err) {
        await this.docRef.set({ leaseUntilMs: 0, leaseToken: null }, { merge: true });
        throw err;
      }
    }
    throw new Error('MyPVIT secret renewal is busy');
  }

  /** Test helper. */
  static clearMemory() {
    StoredPvitSecret.memory.clear();
  }
}
