import { FieldPath, type Firestore } from 'firebase-admin/firestore';
import { applyStatus, markReading, PAYMENTS, PaymentRecord, readPayment } from './store';
import { Adapter, GatewayId, Http, PaymentStatus } from './types';

/**
 * Reading payments from their providers: for the app's payStatus, the
 * providers' callbacks and the scheduled sweep. Kept apart from index.ts
 * (which starts Firebase at import) so it can be tested with fakes.
 */
export interface FlowDeps {
  db: Firestore;
  http: Http;
  sealKey: () => string;
  adapterOf: (gateway: GatewayId, sandbox: boolean) => { config: unknown; adapter: Adapter<unknown> };
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  warn?: (message: string, data: Record<string, unknown>) => void;
}

export const SETTLED: PaymentStatus[] = ['paid', 'mismatch'];

/** Status reads for one payment are at least this far apart. */
export const READ_GAP_MS = 2500;

/** A payment still pending after this long is closed as expired by the sweep. */
export const STALE_MS = 48 * 3600 * 1000;

/** The sweep reads a payment again only when its last read is older than this. */
export const SWEEP_AGAIN_MS = 120_000;

export class PaymentFlow {
  private readonly now: () => number;
  private readonly sleep: (ms: number) => Promise<void>;
  private readonly warn: (message: string, data: Record<string, unknown>) => void;

  constructor(private readonly d: FlowDeps) {
    this.now = d.now ?? Date.now;
    this.sleep = d.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms)));
    this.warn = d.warn ?? (() => undefined);
  }

  /**
   * How long ago [r] was last read. A read time in the future cannot be
   * ours (the field is outside the seal): it counts as never read.
   */
  sinceRead(r: PaymentRecord, now = this.now()): number {
    const last = r.lastCheckedAtMs ?? 0;
    return last > now ? Number.POSITIVE_INFINITY : now - last;
  }

  read(id: string): Promise<PaymentRecord | null> {
    return readPayment(this.d.db, id, this.d.sealKey());
  }

  /**
   * Reads the provider's status for [r] (in the mode it was made in) and
   * applies it. The read is recorded first, so a failed read still spaces
   * the next one.
   */
  async refresh(r: PaymentRecord): Promise<PaymentRecord> {
    if (!r.providerRef || !r.sealed) return r;
    const { config, adapter } = this.d.adapterOf(r.gateway, r.env === 'test');
    await markReading(this.d.db, r.id, this.now());
    const p = await adapter.status(config, r.providerRef, this.d.http);
    return (await applyStatus(this.d.db, r.id, this.d.sealKey(), p, this.now())) ?? r;
  }

  /**
   * Applies the provider's own status read for payment [id] of [gateway]. The
   * callback only says which payment to read; what it says about the payment
   * is never applied. A callback is never dropped: inside [READ_GAP_MS] of the
   * last read it waits out the rest of the gap (the MyPVIT callback is
   * unsigned: anyone may call it, and the gap keeps its reads apart), and a
   * read that fails is tried [attempts] times in all; then it throws.
   */
  async confirm(gateway: GatewayId, id: string | undefined, providerRef: string | undefined, attempts: number): Promise<PaymentRecord | null> {
    if (!id || !/^[A-Za-z0-9]{10,40}$/.test(id)) return null;
    let rec = await this.read(id);
    if (!rec || rec.gateway !== gateway || !rec.sealed) return null;
    if (providerRef && rec.providerRef && providerRef !== rec.providerRef) return null;
    for (let attempt = 1; ; attempt++) {
      if (SETTLED.includes(rec.status)) return rec;
      const wait = READ_GAP_MS - this.sinceRead(rec);
      if (wait > 0) {
        await this.sleep(Math.min(wait, READ_GAP_MS));
        rec = (await this.read(id)) ?? rec;
        if (SETTLED.includes(rec.status) || !rec.sealed) return rec;
      }
      try {
        return await this.refresh(rec);
      } catch (e) {
        if (attempt >= attempts) throw e;
        this.warn('confirm: status read failed, trying again', { id, attempt, error: (e as Error).message });
        await this.sleep(1000 * attempt);
        rec = (await this.read(id)) ?? rec;
      }
    }
  }

  /**
   * The scheduled sweep: every pending payment, page by page (in id order,
   * which needs no extra index), until [budgetMs] is spent. A payment pending
   * for more than [STALE_MS] is read once more and, still pending, closed as
   * expired, so the pending set stays small; the others are read when their
   * last read is older than [SWEEP_AGAIN_MS]. Reads run [parallel] at a time.
   */
  async sweep(budgetMs = 240_000, parallel = 4, pageSize = 200): Promise<{ seen: number; read: number; expired: number; done: boolean }> {
    const start = this.now();
    let seen = 0;
    let read = 0;
    let expired = 0;
    let after: string | undefined;
    for (;;) {
      let q = this.d.db.collection(PAYMENTS).where('status', '==', 'pending').orderBy(FieldPath.documentId()).limit(pageSize);
      if (after) q = q.startAfter(after);
      const page = await q.get();
      if (page.empty) return { seen, read, expired, done: true };
      after = page.docs[page.docs.length - 1].id;
      const ids = page.docs.map((doc) => doc.id);
      seen += ids.length;
      for (let i = 0; i < ids.length; i += parallel) {
        if (this.now() - start > budgetMs) return { seen, read, expired, done: false };
        await Promise.all(
          ids.slice(i, i + parallel).map(async (id) => {
            const rec = await this.read(id);
            if (!rec || !rec.sealed || rec.status !== 'pending') return;
            const stale = this.now() - rec.createdAtMs > STALE_MS;
            if (!stale && this.sinceRead(rec) < SWEEP_AGAIN_MS) return;
            try {
              const after = await this.refresh(rec);
              read++;
              if (stale && after.status === 'pending') {
                await applyStatus(this.d.db, id, this.d.sealKey(), { status: 'expired', providerStatus: 'stale_48h' }, this.now());
                expired++;
              }
            } catch (e) {
              this.warn('paySweep read', { id, error: (e as Error).message });
              if (stale) {
                // Never answered in two days: closed, a later callback can still make it paid.
                await applyStatus(this.d.db, id, this.d.sealKey(), { status: 'expired', providerStatus: 'stale_48h_unread' }, this.now());
                expired++;
              }
            }
          }),
        );
      }
      if (page.size < pageSize) return { seen, read, expired, done: true };
    }
  }
}
