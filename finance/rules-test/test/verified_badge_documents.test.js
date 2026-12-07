// Client point 111 (the green "Verified" badge): who may write and read
// documents_verify/{id} and the worker's providers_workers.isDocumentVerify.
// The batches are the apps' own write shapes (.qa/111/map_rules.json):
//  - Worker app submit (spideli_worker document_service submitDocument): set
//    mergeFields [id, type, documents], the entry replaced in place with
//    status 'uploaded', the other entries kept as stored, + providers_workers
//    isDocumentVerify false;
//  - Provider app review (spideli_provider worker_verification_service
//    review): the same merge with the decisions + providers_workers
//    isDocumentVerify true / false;
//  - Driver app upload (driver fire_store_utils uploadDriverDocument): merge,
//    EVERY entry re-serialised by Documents.toJson (driverToJson below);
//  - fleet owner review (driver owner_verification_service): merge + users
//    isDocumentVerify;
//  - Store app upload (vendor fire_store_utils uploadDriverDocument): a
//    transaction, set(merge) {id, type 'vendor', documents} with every other
//    entry kept as stored (extra keys included) and the re-uploaded entry
//    replaced in place (or appended) with status 'uploaded' and its review
//    keys cleared (DriverDocumentModel.withEntry, storeUpload below). The old
//    Store app's whole set() with four-key entries is kept as one labelled
//    case.
// Reviewer links (providers_workers.providerId, users.ownerId) can be forged
// for an account of another kind; the link then reaches only a record of the
// reviewer's holder type.
// Cast: Bob a provider with worker WK1, Carol another provider with worker
// WK2; FLEET a company with driver DRV1, FLEET2 another company with DRV2;
// STORE a store owner; root the admin; Mallory nobody.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, read, rawBatchOf, create, update, merge, ref, inc, BOB, CAROL, MALLORY } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const WK1 = 'wk1'; // Bob's worker (no users doc, as a real worker)
const WK2 = 'wk2'; // Carol's worker
const FLEET = 'fleet1';
const FLEET2 = 'fleet2';
const DRV1 = 'drv1'; // FLEET's company driver
const DRV2 = 'drv2'; // FLEET2's company driver
const STORE = 'store1';
const ROOT = 'root';

const DV = (id) => `documents_verify/${id}`;
const PW = (id) => `providers_workers/${id}`;
const T1 = new Date('2027-06-30T00:00:00Z');
const NOW = new Date('2026-11-18T10:00:00Z');

const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const del = (path) => ({ path, op: 'delete' });

const entry = (documentId, status, extra = {}) => ({ documentId, status, frontImage: `https://img/${documentId}_f.jpg`, backImage: `https://img/${documentId}_b.jpg`, ...extra });

/** Driver app Documents.fromJson -> toJson (driver/lib/models/driver_document_model.dart). */
function driverToJson(e) {
  const extra = { ...e };
  for (const k of ['frontImage', 'status', 'documentId', 'backImage', 'expireAt']) delete extra[k];
  let reason = null;
  for (const k of ['rejectReason', 'rejectionReason', 'reason']) {
    const v = e[k] == null ? null : String(e[k]);
    if (v != null && v.trim() !== '') { reason = v.trim(); break; }
  }
  let expiry = null;
  for (const k of ['expireAt', 'expiryDate', 'expiry_date']) if (e[k] instanceof Date) { expiry = e[k]; break; }
  const out = { ...extra, frontImage: e.frontImage ?? null, status: e.status ?? null, documentId: e.documentId ?? null, backImage: e.backImage ?? null };
  if (expiry) out.expireAt = expiry;
  if (reason) { out.rejectReason = reason; out.rejectionReason = reason; out.reason = reason; } else { delete out.rejectReason; delete out.rejectionReason; delete out.reason; }
  return out;
}

/** The OLD Store app's Documents.toJson: four keys only (before client point 111). */
const oldStoreToJson = (e) => ({ frontImage: e.frontImage ?? null, status: e.status ?? null, documentId: e.documentId ?? null, backImage: e.backImage ?? null });

/** Store app review keys cleared on a new upload (Documents.clearReview, vendor/lib/models/driver_document_model.dart). */
const STORE_REVIEW_KEYS = ['rejectReason', 'rejectionReason', 'reason', 'reviewedAt', 'reviewedBy', 'approvedAt', 'approvedBy', 'rejectedAt', 'rejectedBy'];
/**
 * Store app upload of [id] (verification_details_upload_controller uploadDocument +
 * DriverDocumentModel.withEntry): the stored entry (or a new Documents()) with new
 * images, status 'uploaded', review keys cleared, other keys kept; every other entry raw.
 */
function storeUpload(stored, id) {
  const at = stored.findIndex((e) => e.documentId === id);
  const base = at < 0 ? {} : { ...stored[at] };
  for (const k of STORE_REVIEW_KEYS) delete base[k];
  const fresh = { ...base, frontImage: `https://img/${id}_new_f.jpg`, status: 'uploaded', documentId: id, backImage: `https://img/${id}_new_b.jpg` };
  if (at < 0) return [...stored, fresh];
  return stored.map((e, i) => (i === at ? fresh : e));
}
const storeWrite = (documents) => merge(DV(STORE), { id: STORE, type: 'vendor', documents });

/** Worker app mergeUpload: the entry of [id] replaced in place (or appended) with status 'uploaded'. */
function workerUpload(stored, id) {
  const fresh = { documentId: id, frontImage: `https://img/${id}_new_f.jpg`, backImage: `https://img/${id}_new_b.jpg`, status: 'uploaded', submittedAt: NOW };
  const at = stored.findIndex((e) => e.documentId === id);
  if (at < 0) return [...stored, fresh];
  return stored.map((e, i) => (i === at ? fresh : e)).filter((e, i) => i === at || e.documentId !== id);
}

const workerRecord = (documents) => ({ id: WK1, type: 'worker', documents });
const submit = (uid, documents, type = 'worker') => merge(DV(uid), { id: uid, type, documents });

describe('documents_verify and the worker flag (client point 111)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${BOB}`]: { id: BOB, role: 'provider', firstName: 'Bob', active: true, isDocumentVerify: true },
      [`users/${CAROL}`]: { id: CAROL, role: 'provider', firstName: 'Carol', active: true },
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [PW(WK1)]: { id: WK1, providerId: BOB, firstName: 'Wanda', active: true, isDocumentVerify: false },
      [PW(WK2)]: { id: WK2, providerId: CAROL, firstName: 'Walt', active: true, isDocumentVerify: false },
      [`users/${FLEET}`]: { id: FLEET, role: 'driver', isOwner: true, active: true, isDocumentVerify: true },
      [`users/${FLEET2}`]: { id: FLEET2, role: 'driver', isOwner: true, active: true, isDocumentVerify: true },
      [`users/${DRV1}`]: { id: DRV1, role: 'driver', ownerId: FLEET, active: true, isDocumentVerify: false },
      [`users/${DRV2}`]: { id: DRV2, role: 'driver', ownerId: FLEET2, active: true, isDocumentVerify: false },
      [`users/${STORE}`]: { id: STORE, role: 'vendor', active: true, isDocumentVerify: false },
      [DV(WK1)]: workerRecord([entry('id_card', 'approved', { reviewedBy: BOB, reviewedByRole: 'provider', reviewedAt: NOW }), entry('licence', 'rejected', { rejectReason: 'blurred' })]),
      [DV(WK2)]: { id: WK2, type: 'worker', documents: [entry('id_card', 'uploaded')] },
      // Legacy entries: no backImage, expiry in expiryDate / expiry_date, an empty reason.
      [DV(DRV1)]: { id: DRV1, type: 'driver', documents: [
        { documentId: 'licence', status: 'approved', frontImage: 'https://img/l.jpg', expiryDate: T1, rejectReason: '' },
        { documentId: 'rc', status: 'approved', frontImage: 'https://img/rc.jpg', backImage: 'https://img/rc_b.jpg', expiry_date: T1 },
        entry('insurance', 'rejected', { rejectReason: 'expired' }),
      ] },
      [DV(DRV2)]: { id: DRV2, type: 'driver', documents: [entry('licence', 'uploaded')] },
      [DV(STORE)]: { id: STORE, type: 'vendor', documents: [entry('trade_licence', 'approved', { reviewedAt: NOW }), entry('tax_id', 'uploaded')] },
    });
  });

  // ---- the holder ---------------------------------------------------------

  it('a worker uploads (first record, a re-upload in place, a new type) with the flag lowered in the same transaction', async () => {
    const pw = (v) => update(PW(WK1), { isDocumentVerify: v });
    allowed(await write(WK2, merge(DV(WK2), { id: WK2, type: 'worker', documents: workerUpload([], 'id_card') })), 'first upload');
    const stored = (await read(DV(WK1))).documents;
    allowed(await write(WK1, submit(WK1, workerUpload(stored, 'licence')), pw(false)), 're-upload of the rejected entry, approved one kept raw');
    allowed(await write(WK1, submit(WK1, workerUpload(stored, 'police_check'))), 'a new type appended');
    allowed(await write(WK1, submit(WK1, workerUpload(stored, 'id_card'))), 're-uploading the approved entry (it goes back to uploaded)');
    const fresh = 'wk9';
    allowed(await write(fresh, merge(DV(fresh), { id: fresh, type: 'worker', documents: [entry('id_card', 'uploaded')] })), 'a record with no providers_workers doc yet');
  });

  it('a holder never approves itself: a new approved entry, a flipped entry, a re-serialised entry with another status', async () => {
    denied(await write(WK2, merge(DV('wk2'), { id: WK2, type: 'worker', documents: [entry('id_card', 'approved')] })), 'uploaded -> approved');
    denied(await write('wk9', merge(DV('wk9'), { id: 'wk9', type: 'worker', documents: [entry('id_card', 'approved')] })), 'a new record born approved');
    denied(await write('wk9', merge(DV('wk9'), { id: 'wk9', type: 'worker', documents: [entry('id_card', ' Verified ')] })), "'verified', any case / spaces");
    const stored = (await read(DV(WK1))).documents;
    denied(await write(WK1, submit(WK1, [...stored, entry('police_check', 'approved')])), 'an approved entry appended');
    denied(await write(WK1, submit(WK1, [stored[0], { ...stored[1], status: 'approved' }])), 'rejected -> approved');
    denied(await write(WK1, submit(WK1, [stored[1], stored[0]].map((e) => ({ ...e, status: 'approved' })))), 'swapped and approved');
    const drv = (await read(DV(DRV1))).documents.map(driverToJson);
    denied(await write(DRV1, submit(DRV1, [drv[0], drv[1], { ...drv[2], status: 'approved' }], 'driver')), 'driver re-serialised, rejected -> approved');
    denied(await write(DRV1, submit(DRV1, [{ ...drv[0], frontImage: 'https://img/other.jpg' }, drv[1], drv[2]], 'driver')), 'an approved entry with another image');
    denied(await write(DRV1, submit(DRV1, [{ ...drv[0], expiryDate: new Date('2030-01-01T00:00:00Z') }, drv[1], drv[2]], 'driver')), 'an approved entry with a later legacy expiry');
    for (const status of ['', 'pending', 'APPROVED', null]) {
      denied(await write('wk9', merge(DV('wk9'), { id: 'wk9', type: 'worker', documents: [entry('id_card', status)] })), `a new entry with status ${JSON.stringify(status)} (only uploaded / rejected)`);
    }
    await seed({ [DV(WK1)]: workerRecord([entry('id_card', 'approved', { expireAt: T1, number: 'ID-1' })]) });
    const wk = (await read(DV(WK1))).documents;
    denied(await write(WK1, submit(WK1, [{ ...wk[0], expireAt: new Date('2030-01-01T00:00:00Z') }])), 'an approved entry with a later expireAt');
    denied(await write(WK1, submit(WK1, [{ ...wk[0], backImage: 'https://img/other_b.jpg' }])), 'an approved entry with another back image');
    const { expireAt, ...noExpiry } = wk[0];
    denied(await write(WK1, submit(WK1, [noExpiry])), 'an approved entry losing its expireAt');
    allowed(await write(WK1, submit(WK1, [{ ...wk[0], reviewedAt: NOW, note: 'x' }])), 'other keys of an approved entry are free');
    denied(await write(DRV1, submit(DRV1, [{ ...drv[0], number: 'X1' }, drv[1], drv[2]], 'driver')), 'an approved entry with a number it did not have');
  });

  it('a holder keeps its approved entries, raw or re-serialised with the same decision fields', async () => {
    const stored = (await read(DV(DRV1))).documents;
    allowed(await write(DRV1, submit(DRV1, stored, 'driver')), 'raw entries');
    const drv = stored.map(driverToJson);
    assert.notDeepEqual(drv[0], stored[0], 'the test entry really is re-serialised (backImage null, expireAt added, empty reason dropped)');
    assert.ok(drv[1].expireAt && drv[1].expiry_date, 'legacy expiry_date kept, expireAt added');
    // The driver re-uploads the rejected insurance (in place) and lowers its own flag.
    const reupload = [drv[0], drv[1], driverToJson({ ...stored[2], status: 'uploaded', rejectReason: null, frontImage: 'https://img/ins2.jpg' })];
    allowed(await write(DRV1, submit(DRV1, reupload, 'driver'), update(`users/${DRV1}`, { isDocumentVerify: false })), 'driver upload, every entry re-serialised');
    allowed(await write(DRV1, submit(DRV1, [...drv, driverToJson(entry('permit', 'uploaded'))], 'driver')), 'appended, the others re-serialised');
    allowed(await write(DRV1, submit(DRV1, [drv[0], drv[2]], 'driver')), 'an approved entry dropped (only lowers)');
    // An approved entry moved to another index is kept only when identical.
    const w = (await read(DV(WK1))).documents; // [id_card approved, licence rejected]
    allowed(await write(WK1, submit(WK1, [{ ...w[1], status: 'uploaded' }, w[0]])), 'approved entry moved, identical');
    allowed(await write(WK1, submit(WK1, [entry('a', 'uploaded'), entry('b', 'uploaded'), w[0]])), 'approved entry moved past the old length, identical');
    denied(await write(WK1, submit(WK1, [w[1], { ...w[0], reviewedAt: null }])), 'approved entry moved and changed');
    // Store app: in a transaction, set(merge) with the other entries raw.
    const st = (await read(DV(STORE))).documents; // [trade_licence approved, tax_id uploaded]
    allowed(await write(STORE, storeWrite(storeUpload(st, 'tax_id'))), 'store app re-upload in place, approved entry kept raw');
    allowed(await write(STORE, storeWrite(storeUpload(st, 'fssai'))), 'store app upload appended');
    allowed(await write(STORE, storeWrite(storeUpload(st, 'trade_licence'))), 'store app re-uploading the approved entry (it goes back to uploaded)');
    allowed(await write('store9', merge(DV('store9'), { id: 'store9', type: 'vendor', documents: storeUpload([], 'trade_licence') })), 'store app first upload');
  });

  it("the store app keeps an approved entry's review keys, number and expiry next to a re-upload", async () => {
    await seed({ [DV(STORE)]: { id: STORE, type: 'vendor', documents: [
      entry('trade_licence', 'approved', { expireAt: T1, number: 'TL-9', reviewedAt: NOW, rejectReason: '' }),
      entry('tax_id', 'rejected', { rejectReason: 'blurred', reviewedAt: NOW, number: 'TX-1' }),
    ] } });
    const st = (await read(DV(STORE))).documents;
    const up = storeUpload(st, 'tax_id');
    assert.deepEqual(up[0], st[0], 'the approved entry is written back exactly as stored');
    assert.equal(up[1].number, 'TX-1', 'the re-uploaded entry keeps its other keys');
    assert.ok(!('rejectReason' in up[1]) && !('reviewedAt' in up[1]), 'and loses its review keys');
    allowed(await write(STORE, storeWrite(up)), 'approved entry with rejectReason / reviewedAt / number / expireAt next to the re-upload');
    allowed(await write(STORE, storeWrite(storeUpload(st, 'fssai'))), 'a new type appended');
    // The OLD Store app (before client point 111): a whole set() with every
    // entry cut to four keys drops the approved entry's expireAt / number.
    const old = st.map(oldStoreToJson);
    denied(await write(STORE, create(DV(STORE), { documents: [old[0], oldStoreToJson({ ...st[1], status: 'uploaded' })], id: STORE, type: 'vendor' })), 'old store app: four-key entries');
  });

  it('at most 12 entries; 12 approved entries all through the re-serialised fallback fit the expression budget', async () => {
    const twelve = Array.from({ length: 12 }, (_, i) => entry(`d${i}`, 'uploaded'));
    allowed(await write('wk9', merge(DV('wk9'), { id: 'wk9', type: 'worker', documents: twelve })), '12 entries');
    denied(await write('wk9', merge(DV('wk9'), { id: 'wk9', type: 'worker', documents: [...twelve, entry('d12', 'uploaded')] })), '13 entries');
    // Worst case: every approved entry legacy (no backImage, expiry only in
    // expiry_date), so none is identical after toJson and each goes through
    // dvSameDecision with the deepest expiry fallback.
    const legacy = Array.from({ length: 12 }, (_, i) => ({ documentId: `d${i}`, status: 'approved', frontImage: `https://img/d${i}.jpg`, expiry_date: T1, reviewedAt: NOW }));
    await seed({ [DV(DRV1)]: { id: DRV1, type: 'driver', documents: legacy } });
    const drv = legacy.map(driverToJson);
    allowed(await write(DRV1, submit(DRV1, drv, 'driver')), '12 approved entries on the fallback');
    denied(await write(DRV1, submit(DRV1, [...drv.slice(0, 11), { ...drv[11], frontImage: 'https://img/forged.jpg' }], 'driver')), 'the 12th changed');
  });

  it('a holder writes only its own record, under its own id', async () => {
    denied(await write(WK1, submit(WK2, [entry('id_card', 'uploaded')])), "another worker's record");
    denied(await write(MALLORY, submit(DRV1, (await read(DV(DRV1))).documents, 'driver')), "a stranger on a driver's record");
    denied(await write(WK1, merge(DV(WK1), { id: WK2, type: 'worker', documents: [] })), 'id of someone else');
  });

  // ---- reviewers ----------------------------------------------------------

  /** The provider's review transaction: decisions on the stored list + the recalculated flag. */
  async function providerReview(reviewer, workerId, decide, flag) {
    const stored = (await read(DV(workerId))).documents;
    const ops = [merge(DV(workerId), { id: workerId, type: 'worker', documents: stored.map(decide) })];
    if (flag !== undefined) ops.push(update(PW(workerId), { isDocumentVerify: flag }));
    return write(reviewer, ...ops);
  }
  const approveAll = (e) => ({ ...e, status: 'approved', reviewedAt: NOW, reviewedBy: BOB, reviewedByRole: 'provider' });

  it("the worker's provider reviews it and sets its flag true, then false", async () => {
    allowed(await providerReview(BOB, WK1, approveAll, true), 'approve all + flag true');
    assert.equal((await read(PW(WK1))).isDocumentVerify, true);
    const reject = (e) => (e.documentId === 'licence' ? { ...e, status: 'rejected', rejectReason: 'expired', reviewedAt: NOW, reviewedBy: BOB } : e);
    allowed(await providerReview(BOB, WK1, reject, false), 'reject one + flag false');
    // A review on a worker with no record yet (create with the three keys only).
    await seed({ [PW('wk3')]: { id: 'wk3', providerId: BOB, isDocumentVerify: false } });
    allowed(await write(BOB, merge(DV('wk3'), { id: 'wk3', type: 'worker', documents: [] })), 'create by the reviewer');
  });

  it("another provider, a stranger or the worker's provider on the wrong type is refused", async () => {
    denied(await providerReview(CAROL, WK1, approveAll), "Carol on Bob's worker");
    denied(await providerReview(BOB, WK2, approveAll), "Bob on Carol's worker");
    denied(await providerReview(MALLORY, WK1, approveAll), 'a stranger');
    const stored = (await read(DV(WK1))).documents;
    denied(await write(BOB, merge(DV(WK1), { id: WK1, type: 'driver', documents: stored.map(approveAll) })), 'reviewer changing type');
    denied(await write(BOB, merge(DV(WK1), { id: WK1, type: 'worker', documents: stored.map(approveAll), approvedBy: BOB })), 'a key other than id / type / documents');
    await seed({ [DV(WK1)]: { id: WK1, type: 'vendor', documents: stored } });
    denied(await write(BOB, merge(DV(WK1), { id: WK1, type: 'worker', documents: stored.map(approveAll) })), "a record of another holder type");
    // The provider never reviews its own record, and never through the reviewer branch on a users record.
    await seed({ [DV(BOB)]: { id: BOB, type: 'provider', documents: [entry('trade', 'uploaded')] } });
    denied(await write(BOB, merge(DV(BOB), { id: BOB, type: 'provider', documents: [entry('trade', 'approved')] })), 'own record');
    denied(await write(BOB, merge(DV(DRV1), { id: DRV1, type: 'driver', documents: [] })), "a provider on a driver's record");
  });

  it("the fleet owner reviews its company driver and sets the driver's flag", async () => {
    const stored = (await read(DV(DRV1))).documents;
    const reviewed = stored.map((e) => driverToJson({ ...e, status: 'approved', reviewedAt: NOW, reviewedBy: FLEET }));
    allowed(await write(FLEET, merge(DV(DRV1), { id: DRV1, type: 'driver', documents: reviewed }), update(`users/${DRV1}`, { isDocumentVerify: true })), 'approve + flag true');
    assert.equal((await read(`users/${DRV1}`)).isDocumentVerify, true);
    const rejected = reviewed.map((e, i) => (i === 0 ? { ...e, status: 'rejected', rejectReason: 'blurred' } : e));
    allowed(await write(FLEET, merge(DV(DRV1), { id: DRV1, type: 'driver', documents: rejected }), update(`users/${DRV1}`, { isDocumentVerify: false })), 'reject + flag false');
  });

  it("another company's driver, a plain driver claiming the link or a type change is refused", async () => {
    const stored = (await read(DV(DRV2))).documents.map((e) => ({ ...e, status: 'approved' }));
    denied(await write(FLEET, merge(DV(DRV2), { id: DRV2, type: 'driver', documents: stored })), "another owner's driver");
    await seed({ [`users/${FLEET}`]: { id: FLEET, role: 'driver', isOwner: false, active: true } });
    denied(await write(FLEET, merge(DV(DRV1), { id: DRV1, type: 'driver', documents: [] })), 'ownerId names it but it is no fleet owner');
    await seed({ [`users/${FLEET}`]: { id: FLEET, role: 'driver', isOwner: true, active: true, isDocumentVerify: true } });
    denied(await write(FLEET, merge(DV(DRV1), { id: DRV1, type: 'owner', documents: [] })), 'reviewer changing type');
    denied(await write(FLEET, merge(DV(WK1), { id: WK1, type: 'driver', documents: [] })), "a fleet owner on a worker's record");
  });

  it("a forged providers_workers link reaches no driver's, store owner's or provider's record", async () => {
    // Carol (a provider) claims DRV1, STORE and BOB as her workers. Refused
    // since F30 (each has a users profile); a link made before that (seeded)
    // must unlock nothing.
    for (const id of [DRV1, STORE, BOB]) {
      const link = { id, providerId: CAROL, active: true, isDocumentVerify: false };
      denied(await write(CAROL, create(PW(id), link)), `forged worker link on ${id}`);
      await seed({ [PW(id)]: link });
    }
    await seed({ [DV(BOB)]: { id: BOB, type: 'provider', documents: [entry('trade', 'uploaded')] } });
    for (const [id, type] of [[DRV1, 'driver'], [STORE, 'vendor'], [BOB, 'provider']]) {
      const stored = (await read(DV(id))).documents;
      denied(await as(CAROL).get(DV(id)), `read of a ${type} record`);
      denied(await write(CAROL, merge(DV(id), { id, type: 'worker', documents: stored.map(approveAll) })), `review of a ${type} record`);
      denied(await write(CAROL, merge(DV(id), { id, type: 'worker', documents: stored })), `retyping a ${type} record as worker`);
    }
    // An untyped (legacy Driver-app) record is not the provider's either.
    await seed({ [DV(DRV1)]: { id: DRV1, documents: [entry('licence', 'uploaded')] } });
    denied(await as(CAROL).get(DV(DRV1)), 'read of an untyped record');
    denied(await write(CAROL, merge(DV(DRV1), { id: DRV1, type: 'worker', documents: [] })), 'typing an untyped record as worker');
    // Her real worker's record stays readable and reviewable.
    allowed(await as(CAROL).get(DV(WK2)), 'her own worker');
    allowed(await providerReview(CAROL, WK2, approveAll), 'her own worker reviewed');
  });

  it("a forged users link reaches no worker's or store owner's record", async () => {
    // FLEET creates users/WK1 as its company driver (a worker has no users doc).
    // Refused since F30 (it has a providers_workers one); a link made before
    // that (seeded) must unlock nothing.
    const link = { id: WK1, role: 'driver', ownerId: FLEET, vendorID: '', active: true, isDocumentVerify: false };
    denied(await write(FLEET, create(`users/${WK1}`, link)), 'forged driver link on a worker');
    await seed({ [`users/${WK1}`]: link });
    const wk = (await read(DV(WK1))).documents;
    denied(await as(FLEET).get(DV(WK1)), "read of a worker's record");
    denied(await write(FLEET, merge(DV(WK1), { id: WK1, type: 'driver', documents: wk })), "retyping a worker's record as driver");
    // A store owner's users doc pointing at the fleet owner (however it got there).
    await seed({ [`users/${STORE}`]: { id: STORE, role: 'vendor', ownerId: FLEET, active: true, isDocumentVerify: false } });
    const st = (await read(DV(STORE))).documents;
    denied(await as(FLEET).get(DV(STORE)), "read of a store owner's record");
    denied(await write(FLEET, merge(DV(STORE), { id: STORE, type: 'driver', documents: st })), "retyping a store owner's record as driver");
    // Its real driver's record, typed or untyped (legacy Driver app), stays its own.
    allowed(await as(FLEET).get(DV(DRV1)), 'its own driver');
    await seed({ [DV(DRV1)]: { id: DRV1, documents: [entry('licence', 'uploaded')] } });
    allowed(await as(FLEET).get(DV(DRV1)), "its own driver's untyped record");
    allowed(await write(FLEET, merge(DV(DRV1), { id: DRV1, type: 'driver', documents: [entry('licence', 'approved')] })), "its own driver's untyped record reviewed");
  });

  it('the admin writes any record, approvals included', async () => {
    const stored = (await read(DV(STORE))).documents;
    allowed(await write(ROOT, merge(DV(STORE), { id: STORE, type: 'vendor', documents: stored.map((e) => ({ ...e, status: 'approved' })) })), 'store owner approved');
    allowed(await write(ROOT, merge(DV(WK2), { id: WK2, type: 'worker', documents: [entry('id_card', 'approved')] })), 'a worker');
  });

  // ---- reads --------------------------------------------------------------

  it('read by the holder, its provider, its fleet owner and the admin; never by anyone else', async () => {
    allowed(await as(WK1).get(DV(WK1)), 'worker');
    allowed(await as(BOB).get(DV(WK1)), 'its provider');
    allowed(await as(DRV1).get(DV(DRV1)), 'driver');
    allowed(await as(FLEET).get(DV(DRV1)), 'its fleet owner');
    allowed(await as(STORE).get(DV(STORE)), 'store owner');
    // A record not written yet reads as missing (404), not refused.
    assert.equal((await as(BOB).get(DV(BOB))).status, 404, 'own missing record');
    await seed({ [PW('wk3')]: { id: 'wk3', providerId: BOB } });
    assert.equal((await as(BOB).get(DV('wk3'))).status, 404, "its worker's missing record");
    denied(await as(CAROL).get(DV('wk3')), "another provider's worker's missing record");
    for (const path of [DV(WK1), DV(DRV1), DV(STORE)]) allowed(await as(ROOT).get(path), `admin ${path}`);
    denied(await as(MALLORY).get(DV(WK1)), 'stranger, worker record');
    denied(await as(MALLORY).get(DV(DRV1)), 'stranger, driver record');
    denied(await as(CAROL).get(DV(WK1)), 'another provider');
    denied(await as(FLEET2).get(DV(DRV1)), 'another fleet owner');
    denied(await as(WK1).get(DV(WK2)), 'another worker');
    denied(await as(DRV1).get(DV(STORE)), 'a driver on a store');
  });

  it('list queries are the admin\'s only (the provider app reads per document)', async () => {
    const byId = { where: [['__name__', 'in', [ref(DV(WK1))]]] };
    denied(await as(BOB).query('documents_verify', byId), 'provider whereIn on the id, own worker only');
    denied(await as(BOB).query('documents_verify', { where: [['type', '==', 'worker']] }), 'provider by type');
    denied(await as(WK1).query('documents_verify', byId), 'the holder');
    const r = await as(ROOT).query('documents_verify', byId);
    allowed(r, 'admin');
    assert.deepEqual(r.docs.map((d) => d.id), [WK1]);
    allowed(await as(ROOT).query('documents_verify', { where: [['type', '==', 'driver']] }), 'admin by type');
  });

  it('delete by the holder or the admin only', async () => {
    denied(await write(BOB, del(DV(WK1))), 'its provider');
    denied(await write(FLEET, del(DV(DRV1))), 'its fleet owner');
    denied(await write(MALLORY, del(DV(STORE))), 'a stranger');
    allowed(await write(WK1, del(DV(WK1))), 'the worker');
    allowed(await write(ROOT, del(DV(DRV1))), 'the admin');
  });

  // ---- providers_workers.isDocumentVerify ---------------------------------

  it("the worker's provider raises and lowers the flag; the worker only lowers it; nobody else changes it", async () => {
    const flag = (v) => update(PW(WK1), { isDocumentVerify: v });
    denied(await write(WK1, flag(true)), 'the worker raising its own');
    denied(await write(CAROL, flag(true)), 'another provider');
    denied(await write(MALLORY, flag(true)), 'a stranger');
    allowed(await write(BOB, flag(true)), 'its provider raises');
    denied(await write(MALLORY, flag(false)), 'a stranger lowering');
    denied(await write(CAROL, flag(false)), 'another provider lowering');
    allowed(await write(WK1, flag(false)), 'the worker lowers (its submit)');
    allowed(await write(BOB, flag(true)), 'raised again');
    allowed(await write(BOB, flag(false)), 'its provider lowers');
    allowed(await write(ROOT, flag(true)), 'the admin');
    // The worker's own profile save (no flag in User.toJson) still passes with the flag true.
    allowed(await write(WK1, merge(PW(WK1), { firstName: 'Wanda B', online: true })), 'worker profile save');
    // A customer rating: review increments only.
    allowed(await write(MALLORY, update(PW(WK1), { reviewsCount: inc(1), reviewsSum: inc(5) })), 'customer review increment');
  });

  it('a provider still creates its worker unverified only', async () => {
    allowed(await write(BOB, create(PW('wk4'), { id: 'wk4', providerId: BOB, active: true, isDocumentVerify: false })), 'created false');
    denied(await write(BOB, create(PW('wk5'), { id: 'wk5', providerId: BOB, active: true, isDocumentVerify: true })), 'created verified');
  });
});
