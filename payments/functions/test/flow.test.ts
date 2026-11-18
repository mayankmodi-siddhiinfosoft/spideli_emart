import assert from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { Firestore } from 'firebase-admin/firestore';
import { PaymentFlow, READ_GAP_MS, STALE_MS } from '../src/flow';
import { createPayment, markStarted, PAYMENTS, readPayment } from '../src/store';
import { Adapter, GatewayId, ProviderStatus } from '../src/types';
import { FakeDb } from './fakes';

const KEY = 'seal-key-0123456789abcdef0123456789abcdef';
const base = { uid: 'u1', gateway: 'myCoolPay' as GatewayId, amount: 5000, currency: 'XAF', purpose: { kind: 'order' }, regionId: 'cm', env: 'live' as const };

/** A provider whose status answers are scripted; each read is counted. */
function provider(answers: Array<ProviderStatus | Error>) {
  const reads: string[] = [];
  const adapter: Adapter<unknown> = {
    start: async () => ({ providerRef: 'x', checkoutUrl: 'x' }),
    status: async (_c, ref) => {
      reads.push(ref);
      const a = answers.length > 1 ? answers.shift()! : answers[0];
      if (a instanceof Error) throw a;
      return a;
    },
  };
  return { adapter, reads };
}

const PAID: ProviderStatus = { status: 'paid', providerStatus: 'SUCCESS', amount: 5000, currency: 'XAF' };
const PENDING: ProviderStatus = { status: 'pending', providerStatus: 'PENDING' };

describe('reading payments (PaymentFlow)', () => {
  let db: FakeDb;
  let now: number;
  let slept: number[];
  const fs = () => db as unknown as Firestore;
  const flowWith = (adapter: Adapter<unknown>) =>
    new PaymentFlow({ db: fs(), http: async () => new Response(''), sealKey: () => KEY, adapterOf: () => ({ config: {}, adapter }), now: () => now, sleep: async (ms) => { slept.push(ms); now += ms; } });

  async function started(id: string, at = now) {
    await createPayment(fs(), id, KEY, base, at);
    await markStarted(fs(), id, KEY, `REF-${id}`, 'https://pay');
  }

  beforeEach(() => {
    db = new FakeDb();
    now = 10_000_000;
    slept = [];
  });

  it('a read time in the future counts as never read, not as just read', async () => {
    await started('Pay0000000001');
    db.docs.set(`${PAYMENTS}/Pay0000000001`, { ...db.docs.get(`${PAYMENTS}/Pay0000000001`), lastCheckedAtMs: now + 10 ** 9 });
    const f = flowWith(provider([PENDING]).adapter);
    const r = await readPayment(fs(), 'Pay0000000001', KEY);
    assert.equal(f.sinceRead(r!), Number.POSITIVE_INFINITY);
  });

  it('a callback just after a read waits out the gap, then reads: it is never dropped', async () => {
    await started('Pay0000000002');
    const p = provider([PENDING, PAID]);
    const f = flowWith(p.adapter);
    await f.refresh((await f.read('Pay0000000002'))!); // the app's last read: pending
    now += 1000; // the callback, 1 s later
    const r = await f.confirm('myCoolPay', 'Pay0000000002', 'REF-Pay0000000002', 3);
    assert.equal(r?.status, 'paid');
    assert.deepEqual(slept, [READ_GAP_MS - 1000]);
    assert.equal(p.reads.length, 2);
  });

  it('a failed read is tried again, and the error comes out after the last try (Sebpay is then answered 503)', async () => {
    await started('Pay0000000003');
    const ok = provider([new Error('timeout'), PAID]);
    assert.equal((await flowWith(ok.adapter).confirm('myCoolPay', 'Pay0000000003', undefined, 3))?.status, 'paid');
    await started('Pay0000000004');
    const down = provider([new Error('down')]);
    await assert.rejects(flowWith(down.adapter).confirm('myCoolPay', 'Pay0000000004', undefined, 2), /down/);
    assert.equal(down.reads.length, 2);
  });

  it('a callback for another reference, another gateway or a bad id reads nothing', async () => {
    await started('Pay0000000005');
    const p = provider([PAID]);
    const f = flowWith(p.adapter);
    assert.equal(await f.confirm('myCoolPay', 'Pay0000000005', 'SOMEONE-ELSE', 2), null);
    assert.equal(await f.confirm('sebpayCm', 'Pay0000000005', undefined, 2), null);
    assert.equal(await f.confirm('myCoolPay', 'bad id!', undefined, 2), null);
    assert.equal(p.reads.length, 0);
  });

  it('the sweep reads every pending payment, page after page, not only the first ones', async () => {
    for (let i = 0; i < 7; i++) await started(`Pay000000010${i}`, now - 10 * 60_000);
    const p = provider([PENDING]);
    const r = await flowWith(p.adapter).sweep(240_000, 2, 3);
    assert.equal(r.seen, 7);
    assert.equal(r.read, 7);
    assert.equal(r.done, true);
  });

  it('the sweep leaves a payment read in the last 2 minutes, and finds a lost paid one', async () => {
    await started('Pay0000000201');
    await started('Pay0000000202');
    const p = provider([PAID]);
    const f = flowWith(p.adapter);
    db.docs.set(`${PAYMENTS}/Pay0000000201`, { ...db.docs.get(`${PAYMENTS}/Pay0000000201`), lastCheckedAtMs: now - 30_000 });
    db.docs.set(`${PAYMENTS}/Pay0000000202`, { ...db.docs.get(`${PAYMENTS}/Pay0000000202`), lastCheckedAtMs: now - 5 * 60_000 });
    const r = await f.sweep();
    assert.equal(r.read, 1);
    assert.equal((await f.read('Pay0000000202'))?.status, 'paid');
    assert.equal((await f.read('Pay0000000201'))?.status, 'pending');
  });

  it('a payment pending for two days is closed as expired, so it leaves the sweep; a later success still counts', async () => {
    await started('Pay0000000301', now - STALE_MS - 60_000);
    const f = flowWith(provider([PENDING]).adapter);
    const r = await f.sweep();
    assert.equal(r.expired, 1);
    assert.equal((await f.read('Pay0000000301'))?.status, 'expired');
    assert.equal((await f.read('Pay0000000301'))?.sealed, true);
    assert.equal((await flowWith(provider([PAID]).adapter).refresh((await f.read('Pay0000000301'))!)).status, 'paid');
  });

  it('the sweep stops when its time is spent', async () => {
    for (let i = 0; i < 6; i++) await started(`Pay000000040${i}`, now - 10 * 60_000);
    const slow: Adapter<unknown> = { start: async () => ({ providerRef: 'x', checkoutUrl: 'x' }), status: async () => { now += 50_000; return PENDING; } };
    const r = await flowWith(slow).sweep(100_000, 1, 10);
    assert.equal(r.done, false);
    assert.ok(r.read < 6);
  });
});
