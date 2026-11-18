import assert from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';
import { Firestore } from 'firebase-admin/firestore';
import { canonical, decrypt, encrypt, sealOf } from '../src/seal';
import { applyStatus, createPayment, markFailedToStart, markReading, markStarted, nextStatus, PAYMENTS, readPayment, RUNTIME, StoredPvitSecret, TamperedRecordError } from '../src/store';
import { GatewayId } from '../src/types';

import { fakeHttp, FakeDb } from './fakes';

const KEY = 'seal-key-0123456789abcdef0123456789abcdef';
const BOX = 'box-secret-0123456789abcdef0123456789abcd';

describe('payment status rules', () => {
  it('paid is never taken back, and a short payment is a mismatch, not paid', () => {
    assert.equal(nextStatus('pending', 5000, 'XAF', { status: 'paid', providerStatus: 'SUCCESS', amount: 5000, currency: 'XAF' }), 'paid');
    assert.equal(nextStatus('paid', 5000, 'XAF', { status: 'failed', providerStatus: 'FAILED' }), 'paid');
    assert.equal(nextStatus('pending', 5000, 'XAF', { status: 'paid', providerStatus: 'SUCCESS', amount: 4999 }), 'mismatch');
    assert.equal(nextStatus('pending', 5000, 'XAF', { status: 'paid', providerStatus: 'SUCCESS', amount: 5100 }), 'paid', 'fees on top are fine');
    assert.equal(nextStatus('pending', 5000, 'XAF', { status: 'paid', providerStatus: 'SUCCESS', currency: 'GNF' }), 'mismatch');
    assert.equal(nextStatus('mismatch', 5000, 'XAF', { status: 'paid', providerStatus: 'SUCCESS', amount: 5000 }), 'mismatch', 'the admin decides');
  });

  it('an open answer never reopens a settled payment, a later success still counts', () => {
    assert.equal(nextStatus('failed', 5000, 'XAF', { status: 'pending', providerStatus: 'open' }), 'failed');
    assert.equal(nextStatus('created', 5000, 'XAF', { status: 'pending', providerStatus: 'open' }), 'pending');
    assert.equal(nextStatus('failed', 5000, 'XAF', { status: 'paid', providerStatus: 'approved', amount: 5000 }), 'paid', 'Sebpay: a retry on the same page succeeded');
    assert.equal(nextStatus('pending', 5000, 'XAF', { status: 'expired', providerStatus: 'expired' }), 'expired');
  });
});

describe('sealed payment records', () => {
  let db: FakeDb;
  const fs = () => db as unknown as Firestore;
  beforeEach(() => {
    db = new FakeDb();
  });

  const base = { uid: 'u1', gateway: 'myCoolPay' as GatewayId, amount: 5000, currency: 'XAF', purpose: { kind: 'order' }, regionId: 'r-cm', env: 'live' as const };

  it('a record is read back as sealed, and moves to paid on the provider\'s word', async () => {
    await createPayment(fs(), 'P1', KEY, base, 1000);
    const r = await readPayment(fs(), 'P1', KEY);
    assert.equal(r?.sealed, true);
    assert.equal(r?.status, 'created');
    const after = await applyStatus(fs(), 'P1', KEY, { status: 'paid', providerStatus: 'SUCCESS', amount: 5000, currency: 'XAF' }, 2000);
    assert.equal(after?.status, 'paid');
    assert.equal(after?.paidAmount, 5000);
    const again = await readPayment(fs(), 'P1', KEY);
    assert.equal(again?.sealed, true, 'the server re-seals what it writes');
    assert.equal(again?.status, 'paid');
  });

  it('a record changed by anyone else is not trusted, and not moved', async () => {
    await createPayment(fs(), 'P2', KEY, base, 1000);
    const path = `${PAYMENTS}/P2`;
    db.docs.set(path, { ...db.docs.get(path), status: 'paid' }); // a client writes "paid"
    const r = await readPayment(fs(), 'P2', KEY);
    assert.equal(r?.sealed, false);
    const sealBefore = db.docs.get(path)?.seal;
    const after = await applyStatus(fs(), 'P2', KEY, { status: 'pending', providerStatus: 'PENDING' });
    assert.equal(after?.sealed, false, 'left alone');
    const stored = await readPayment(fs(), 'P2', KEY);
    assert.equal(stored?.sealed, false, 'still unsealed in the database: never re-sealed as paid');
    assert.equal(db.docs.get(path)?.seal, sealBefore, 'the seal was not rewritten');

    await createPayment(fs(), 'P3', KEY, base, 1000);
    db.docs.set(`${PAYMENTS}/P3`, { ...db.docs.get(`${PAYMENTS}/P3`), amount: 10 }); // a client lowers the amount
    assert.equal((await readPayment(fs(), 'P3', KEY))?.sealed, false);
  });

  it('a client "paid" written while the provider is asked is refused, never sealed', async () => {
    await createPayment(fs(), 'P4', KEY, base, 1000);
    const path = `${PAYMENTS}/P4`;
    db.docs.set(path, { ...db.docs.get(path), status: 'paid' }); // written during adapter.start
    await assert.rejects(markStarted(fs(), 'P4', KEY, 'REF4', 'https://pay/4'), TamperedRecordError);
    const r = await readPayment(fs(), 'P4', KEY);
    assert.equal(r?.sealed, false, 'still unsealed: never read as paid');
    await markFailedToStart(fs(), 'P4', KEY, 'x');
    assert.equal((await readPayment(fs(), 'P4', KEY))?.sealed, false, 'nor sealed by the failure path');
  });

  it('a start the provider refused leaves a sealed failed record, never paid', async () => {
    await createPayment(fs(), 'P7', KEY, base, 1000);
    await markFailedToStart(fs(), 'P7', KEY, 'gateway_refused');
    const r = await readPayment(fs(), 'P7', KEY);
    assert.equal(r?.sealed, true);
    assert.equal(r?.status, 'failed');
    assert.equal(r?.providerRef, null);
    assert.equal(db.docs.get(`${PAYMENTS}/P7`)?.error, 'gateway_refused');
  });

  it('a read is recorded before it happens and does not touch the seal', async () => {
    await createPayment(fs(), 'P8', KEY, base, 1000);
    await markReading(fs(), 'P8', 123456);
    const r = await readPayment(fs(), 'P8', KEY);
    assert.equal(r?.lastCheckedAtMs, 123456);
    assert.equal(r?.sealed, true);
  });

  it('a start that failed leaves a sealed failed record; a changed amount there is not sealed', async () => {
    await createPayment(fs(), 'P5', KEY, base, 1000);
    db.docs.set(`${PAYMENTS}/P5`, { ...db.docs.get(`${PAYMENTS}/P5`), amount: 1, providerRef: 'old-paid' });
    await markFailedToStart(fs(), 'P5', KEY, 'refused');
    const r = await readPayment(fs(), 'P5', KEY);
    assert.equal(r?.sealed, false);
    assert.equal(r?.status, 'created', 'left as found');
  });

  it('a sealed paid record copied onto another payment is not trusted there', async () => {
    await createPayment(fs(), 'PAID1', KEY, { ...base, amount: 100 }, 1000);
    await markStarted(fs(), 'PAID1', KEY, 'R1', 'https://pay/1');
    await applyStatus(fs(), 'PAID1', KEY, { status: 'paid', providerStatus: 'SUCCESS', amount: 100 });
    await createPayment(fs(), 'NEW1', KEY, { ...base, amount: 500000 }, 2000);
    db.docs.set(`${PAYMENTS}/NEW1`, { ...db.docs.get(`${PAYMENTS}/PAID1`) }); // the whole paid record, copied
    const r = await readPayment(fs(), 'NEW1', KEY);
    assert.equal(r?.sealed, false);
    assert.equal((await readPayment(fs(), 'PAID1', KEY))?.sealed, true, 'the original is still good');
  });

  it('a started payment is pending with its reference, sealed', async () => {
    await createPayment(fs(), 'P6', KEY, base, 1000);
    await markStarted(fs(), 'P6', KEY, 'REF6', 'https://pay/6');
    const r = await readPayment(fs(), 'P6', KEY);
    assert.equal(r?.sealed, true);
    assert.equal(r?.status, 'pending');
    assert.equal(r?.providerRef, 'REF6');
    await assert.rejects(markStarted(fs(), 'P6', KEY, 'OTHER', 'https://x'), TamperedRecordError, 'only once');
  });

  it('the seal does not depend on field order', () => {
    assert.equal(canonical({ b: 1, a: { d: 2, c: [3] } }), canonical({ a: { c: [3], d: 2 }, b: 1 }));
    assert.equal(sealOf('k', { a: 1, b: 2 }), sealOf('k', { b: 2, a: 1 }));
    assert.notEqual(sealOf('k', { a: 1 }), sealOf('other', { a: 1 }));
  });
});

describe('the MyPVIT secret kept between calls', () => {
  const config = { accountCode: 'ACC_TEST1', password: 'pw', codes: { secret: 'SEC1', link: 'L', status: 'S', callback: 'C', successRedirect: 'O', failedRedirect: 'K' } };

  beforeEach(() => StoredPvitSecret.clearMemory());

  it('renews once, keeps it encrypted, and every instance reuses it until it is about to expire', async () => {
    const db = new FakeDb();
    let now = 1_000_000;
    const { http, calls } = fakeHttp([{ match: (c) => c.url.includes('renew-secret'), json: { secret: 'sk_live_1', expires_in: 3600 } }]);
    const a = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX, () => now);
    assert.equal(await a.get(), 'sk_live_1');
    const stored = db.docs.get(`${RUNTIME}/mypvit_ACC_TEST1`)!;
    assert.equal(JSON.stringify(stored).includes('sk_live_1'), false, 'never stored in clear');
    assert.equal(JSON.parse(decrypt(`${BOX}:ACC_TEST1`, stored.box as Record<string, unknown>)!).s, 'sk_live_1');
    StoredPvitSecret.clearMemory(); // another instance
    const b = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX, () => now);
    assert.equal(await b.get(), 'sk_live_1');
    assert.equal(calls.length, 1, 'no second renewal');
    now += 3600 * 1000; // an hour later
    StoredPvitSecret.clearMemory();
    await b.get();
    assert.equal(calls.length, 2, 'renewed once it ran out');
  });

  it('a key PVit refused is renewed, even if it looks fresh', async () => {
    const db = new FakeDb();
    let n = 0;
    const { http } = fakeHttp([{ match: () => true, json: { get secret() { return `sk_${++n}`; }, expires_in: 3600 } as unknown as Record<string, unknown> }]);
    const s = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX);
    const first = await s.get();
    const second = await s.get(first);
    assert.notEqual(second, first);
  });

  it('a lease set far in the future by someone else does not block renewals', async () => {
    const db = new FakeDb();
    const now = 9_000_000;
    db.docs.set(`${RUNTIME}/mypvit_ACC_TEST1`, { leaseUntilMs: now + 10 * 365 * 24 * 3600 * 1000 });
    const { http } = fakeHttp([{ match: () => true, json: { secret: 'renewed', expires_in: 3600 } }]);
    const s = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX, () => now, async () => undefined);
    assert.equal(await s.get(), 'renewed');
  });

  it('an expiry written outside the encrypted box changes nothing', async () => {
    const db = new FakeDb();
    let now = 7_000_000;
    const { http, calls } = fakeHttp([{ match: () => true, json: { secret: 'k1', expires_in: 3600 } }]);
    const s = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX, () => now);
    await s.get();
    StoredPvitSecret.clearMemory();
    now += 3600 * 1000;
    db.docs.set(`${RUNTIME}/mypvit_ACC_TEST1`, { ...db.docs.get(`${RUNTIME}/mypvit_ACC_TEST1`), expiresAtMs: now + 10 ** 12 });
    await s.get();
    assert.equal(calls.length, 2, 'renewed: the stored key had really expired');
  });

  it('a key another instance stored just before the lease is taken is used, not renewed again', async () => {
    const db = new FakeDb();
    const now = 3_000_000;
    const { http, calls } = fakeHttp([{ match: () => true, json: { secret: 'mine', expires_in: 3600 } }]);
    const s = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX, () => now);
    // The first read finds nothing; the other instance stores its key before our transaction.
    const realRun = db.runTransaction.bind(db);
    let first = true;
    (db as unknown as { runTransaction: typeof db.runTransaction }).runTransaction = async (fn) => {
      if (first) {
        first = false;
        db.docs.set(`${RUNTIME}/mypvit_ACC_TEST1`, { box: encrypt(`${BOX}:ACC_TEST1`, JSON.stringify({ s: 'theirs', e: now + 3_000_000 })), leaseUntilMs: 0 });
      }
      return realRun(fn);
    };
    assert.equal(await s.get(), 'theirs');
    assert.equal(calls.length, 0, 'no second renewal');
  });

  it('waits for another instance\'s renewal instead of renewing too', async () => {
    const db = new FakeDb();
    let now = 5_000_000;
    db.docs.set(`${RUNTIME}/mypvit_ACC_TEST1`, { leaseUntilMs: now + 10_000 });
    const { http, calls } = fakeHttp([{ match: () => true, json: { secret: 'mine', expires_in: 3600 } }]);
    const s = new StoredPvitSecret(db as unknown as Firestore, config, http, BOX, () => now, async () => {
      // While we wait, the other instance finishes.
      db.docs.set(`${RUNTIME}/mypvit_ACC_TEST1`, { box: encrypt(`${BOX}:ACC_TEST1`, JSON.stringify({ s: 'theirs', e: now + 3_000_000 })), leaseUntilMs: 0 });
      now += 1000;
    });
    assert.equal(await s.get(), 'theirs');
    assert.equal(calls.length, 0);
  });
});
