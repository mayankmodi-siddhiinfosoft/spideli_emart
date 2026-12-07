// F29 (APP-SPEC-F29-TONTINE-AUTOPAY sections 3, 4 and 6): a member authorizes
// the automatic payment of their tontine contribution. The app only records
// it (tontine_autopay/{tontineId}_{uid}); the admin's daily job pays (Admin
// SDK: seeded here). Batches are built as the app builds them; each test
// breaks one thing.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, CAROL, DAVE, MALLORY, plan, batchOf, create, update, patch, read, later, day, dbl, inc,
  walletId, baseDocs, regionSettings, DELETE, SERVER_TIME, REGION, OFF_REGION, OTHER_REGION,
} from '../lib/fixtures.js';
import { Batch, admin } from '../lib/firestore-rest.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const settings = baseDocs()[`finance_settings/${REGION}_tontines`];
const setAutopay = (autopay) => seed(regionSettings(REGION, { tontines: { ...settings, ...(autopay === undefined ? {} : { autopay }) } }));

const T = 't1';
const PKT = `pkt_${CAROL}_abcdefgh1`;
const WALLET_SOURCE = { type: 'wallet' };
const pocketSource = (id = PKT, extra = {}) => ({ type: 'pocket', pocketId: id, accountId: `pocket_${id}`, pocketName: 'Vacation', ...extra });
const doc = (uid = CAROL, tid = T) => `tontine_autopay/${tid}_${uid}`;

/** The tontine: Alice created it (its only administrator), Bob receives cycle 1; Alice has paid it. [over]: the tontine's own fields. */
function seedTontine({ over = {}, statuses = {}, without: drop = [] } = {}) {
  const t = { id: T, name: 'Family', regionId: REGION, currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active', type: 'group', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], currentCycle: 1, potAccountId: `tontine_${T}`, createdBy: ALICE, createdAt: new Date(), ...over };
  for (const k of drop) delete t[k];
  const docs = {
    [`tontines/${T}`]: t,
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 5000, normalSide: 'credit', status: 'active', lastTxId: '' },
  };
  [BOB, ALICE, CAROL].forEach((uid, i) => {
    docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: uid === ALICE ? 'admin' : 'member', status: statuses[uid] || 'active', payoutPosition: i + 1 };
    docs[`tontine_cycles/${T}_${i + 1}`] = { id: `${T}_${i + 1}`, tontineId: T, number: i + 1, beneficiaryUserId: uid, expectedAmount: 15000, collectedAmount: i === 0 ? 5000 : 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) };
  });
  return seed(docs);
}

/** A tontine without regionId (made before regions): seed() would stamp it, so it is written raw. */
async function seedOldTontine() {
  await seedTontine();
  allowed(await admin.commit(new Batch().update(`tontines/${T}`, { regionId: DELETE })));
  assert.equal('regionId' in (await read(`tontines/${T}`)), false);
}

/** A pocket of [uid] holding [balance] (seeded). */
const pocketDocs = (uid, id, balance = 20000, { status = 'active', accountStatus = status, currency = 'XAF' } = {}) => ({
  [`wallet_pockets/${id}`]: { id, userId: uid, regionId: REGION, name: 'Vacation', purpose: null, status, createdAt: new Date(), updatedAt: new Date() },
  [`financial_accounts/pocket_${id}`]: { id: `pocket_${id}`, kind: 'pocket', userId: uid, currency, balance, normalSide: 'credit', status: accountStatus, lastTxId: '', createdAt: new Date(), updatedAt: new Date() },
});

/** The app's authorization of [uid]. */
const fields = (uid = CAROL, extra = {}, tid = T) => ({
  id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Family', userId: uid, regionId: REGION, enabled: true, daysBefore: 2, amount: 5000, currency: 'XAF',
  source: WALLET_SOURCE, consentText: 'I authorize Spideli Finance to take 5,000 XAF ...', consentAt: SERVER_TIME, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
});
const authorize = (uid = CAROL, extra = {}, path = doc(uid)) => batchOf([create(path, fields(uid, extra))]);
/** The app's change (a new consent): whatever the member may change. */
const change = (extra = {}, path = doc()) => {
  const { id, tontineId, userId, createdAt, ...f } = fields();
  return batchOf([update(path, { ...f, ...extra })]);
};
const stopWrite = (extra = {}, path = doc()) => update(path, { enabled: false, updatedAt: SERVER_TIME, ...extra });
const stop = (extra = {}, path = doc()) => batchOf([stopWrite(extra, path)]);

/** An authorization as it is stored, with what the job wrote. */
const JOB = { lastAttemptAt: new Date(), lastResult: 'failed', lastReason: 'insufficient_funds', lastCycleId: `${T}_1`, lastPaidAt: new Date(), lastTxId: 'tx_1764600000000_JOBJOBJO' };
const stored = (extra = {}, uid = CAROL) => ({ ...fields(uid), consentAt: new Date(), createdAt: new Date(), updatedAt: new Date(), ...extra });

/** TontineWrites.contribute by [uid] (cycle 1), from the wallet or a pocket. */
function contribute(uid, { from = walletId(uid), fundingSource, completes = false, payout = completes } = {}) {
  const id = `${T}_1_${uid}`;
  const p = plan({ type: 'tontine_contribution', from, to: `tontine_${T}`, amount: 5000, userIds: [uid], sourceKind: 'tontine_contributions', sourceId: id, createdBy: uid });
  return [
    create(`tontine_contributions/${id}`, { id, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, userId: uid, amount: 5000, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, funding: 'wallet', ...(fundingSource ? { fundingSource } : {}), paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
    ...p.writes,
    update(`tontine_cycles/${T}_1`, { collectedAmount: inc(5000), ...(completes ? { status: 'payout_pending' } : {}), lastTxId: p.txId, updatedAt: SERVER_TIME }),
    ...(payout ? [create(`tontine_payouts/${T}_1`, { id: `${T}_1`, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, beneficiaryUserId: BOB, amount: 15000, currency: 'XAF', status: 'pending_approval', createdAt: SERVER_TIME })] : []),
  ];
}

/** The job's payment of [uid]'s contribution (Admin SDK), from a pocket; [completes]: the cycle's last one. */
function jobPays(uid, { completes = false, collected = 10000 } = {}) {
  const id = `${T}_1_${uid}`;
  const txId = `tx_${Date.now()}_JOB${uid}`;
  const pkt = `pkt_${uid}_abcdefgh1`;
  return seed({
    [`ledger_transactions/${txId}`]: {
      id: txId, type: 'tontine_contribution', status: 'posted', reference: 'SPF-JOB', currency: 'XAF', lines: [{ accountId: `pocket_${pkt}`, direction: 'debit', amount: 5000 }, { accountId: `tontine_${T}`, direction: 'credit', amount: 5000 }],
      userIds: [uid], accountIds: [`pocket_${pkt}`, `tontine_${T}`], source: { kind: 'tontine_contributions', id }, funding: 'wallet', autopay: true, description: 'Automatic contribution: Family', createdBy: 'system:tontine_autopay', createdAt: new Date(),
    },
    [`tontine_contributions/${id}`]: { id, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, userId: uid, amount: 5000, currency: 'XAF', status: 'paid', reference: 'SPF-JOB', txId, funding: 'wallet', fundingSource: { type: 'pocket', pocketId: pkt, pocketName: 'Vacation', accountId: `pocket_${pkt}` }, autopay: true, paidAt: new Date(), createdAt: new Date() },
    [`tontine_cycles/${T}_1`]: { id: `${T}_1`, tontineId: T, number: 1, beneficiaryUserId: BOB, expectedAmount: 15000, collectedAmount: collected, currency: 'XAF', status: completes ? 'payout_pending' : 'collecting', lastTxId: txId, dueDate: later(day), updatedAt: new Date() },
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: collected, normalSide: 'credit', status: 'active', lastTxId: txId },
    [`tontine_autopay/${T}_${uid}`]: stored({ ...JOB, lastResult: 'paid', lastReason: null, lastTxId: txId }, uid),
    ...(completes ? { [`tontine_payouts/${T}_1`]: { id: `${T}_1`, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, beneficiaryUserId: BOB, amount: 15000, currency: 'XAF', status: 'pending_approval', createdAt: new Date() } } : {}),
  });
}

describe('F29: authorizing the automatic payment', () => {
  beforeEach(async () => {
    await setUp();
    await setAutopay({ enabled: true, maxDaysBefore: 7 });
    await seedTontine();
  });

  it('a member, from the wallet or a pocket, while the tontine runs or forms', async () => {
    allowed(await as(CAROL).commit(authorize()), 'wallet');
    assert.equal((await read(doc())).enabled, true);
    allowed(await as(BOB).commit(authorize(BOB, { daysBefore: 0 })), 'on the due date');
    allowed(await as(ALICE).commit(authorize(ALICE, { daysBefore: 7 })), 'an administrator for their own contribution; the most days');
    await setUp();
    await setAutopay({ enabled: true, maxDaysBefore: 7 });
    await seedTontine({ over: { status: 'forming', currentCycle: 0 } });
    await seed(pocketDocs(CAROL, PKT));
    allowed(await as(CAROL).commit(authorize(CAROL, { source: pocketSource() })), 'a pocket, the tontine forming');
  });

  it('exactly the app\'s fields, the caller\'s own, under their own id', async () => {
    const make = (extra) => as(CAROL).commit(authorize(CAROL, extra));
    const lacking = (k) => { const f = fields(); delete f[k]; return as(CAROL).commit(batchOf([create(doc(), f)])); };
    for (const k of Object.keys(fields())) refused(await lacking(k), `without ${k}`);
    for (const k of Object.keys(JOB)) refused(await make({ [k]: JOB[k] }), `${k} is the job's`);
    refused(await make({ autopay: true }), 'another field');
    refused(await make({ enabled: false }), 'created stopped');
    refused(await make({ enabled: 'true' }), 'enabled as text');
    refused(await make({ userId: BOB }), 'for someone else');
    refused(await make({ id: 'x' }), 'another id field');
    refused(await make({ tontineId: 't2' }), 'another tontine than the id\'s');
    refused(await as(CAROL).commit(authorize(CAROL, {}, doc(BOB))), 'under someone else\'s id');
    refused(await as(CAROL).commit(authorize(BOB)), 'an authorization of Bob\'s by Carol');
    refused(await as(ALICE).commit(authorize(CAROL)), 'by the tontine\'s administrator');
    refused(await as(CAROL).commit(authorize(CAROL, {}, 'tontine_autopay/any')), 'any id');
    refused(await make({ tontineName: 5 }), 'a name that is not text');
    refused(await make({ consentText: '' }), 'no consent text');
    refused(await make({ consentText: 'x'.repeat(2001) }), 'a consent text too long');
    refused(await make({ consentText: null }), 'a null consent text');
    for (const k of ['consentAt', 'createdAt', 'updatedAt']) refused(await make({ [k]: later(-day) }), `${k} from the device`);
    allowed(await make({ consentText: 'x'.repeat(2000) }), 'the longest consent text');
  });

  it('the tontine\'s own contribution, currency and region', async () => {
    const make = (extra) => as(CAROL).commit(authorize(CAROL, extra));
    for (const amount of [4999, 5001, 10000, 0, -5000, dbl(5000), '5000', null]) refused(await make({ amount }), `amount ${JSON.stringify(amount)}`);
    for (const currency of ['EUR', 'xaf', null]) refused(await make({ currency }), `currency ${currency}`);
    for (const regionId of [OFF_REGION, OTHER_REGION, '', null]) refused(await make({ regionId }), `region ${regionId}`);
    allowed(await make({}));
  });

  it('only an active member, of a tontine that forms or runs', async () => {
    refused(await as(MALLORY).commit(authorize(MALLORY)), 'a stranger');
    for (const status of ['invited', 'declined', 'removed', 'restricted']) {
      await seedTontine({ statuses: { [CAROL]: status } });
      refused(await as(CAROL).commit(authorize()), `a member ${status}`);
    }
    await seedTontine({ over: { memberIds: [ALICE, BOB] } });
    refused(await as(CAROL).commit(authorize()), 'an active record, not in memberIds');
    await seedTontine({ over: { adminIds: [ALICE, DAVE] } });
    refused(await as(DAVE).commit(authorize(DAVE)), 'an administrator who is not a member (HR)');
    for (const status of ['completed', 'suspended', 'cancelled']) {
      await seedTontine({ over: { status } });
      refused(await as(CAROL).commit(authorize()), `a tontine ${status}`);
    }
    refused(await as(CAROL).commit(batchOf([create(doc(CAROL, 'none'), fields(CAROL, {}, 'none'))])), 'a tontine that does not exist');
  });

  it('not for a customer restricted for tontines', async () => {
    const restrict = (scopes) => seed({ [`users/${CAROL}`]: { ...baseDocs()[`users/${CAROL}`], financeRestriction: { status: 'restricted', reason: 'insolvency', since: new Date(), scopes } } });
    for (const scopes of [['tontines'], ['all'], []]) {
      await restrict(scopes);
      refused(await as(CAROL).commit(authorize()), `restricted for ${JSON.stringify(scopes)}`);
    }
    await restrict(['loans']);
    allowed(await as(CAROL).commit(authorize()), 'restricted for loans only');
    await restrict(['tontines']);
    refused(await as(CAROL).commit(change({ daysBefore: 3 })), 'a change while restricted');
    allowed(await as(CAROL).commit(stop()), 'a stop while restricted');
  });

  it('the region\'s switch, and the days before: 0 to maxDaysBefore (missing = 7, at most 30)', async () => {
    let n = 0;
    const make = async (daysBefore) => {
      await admin.commit(new Batch().delete(doc()));
      n += 1;
      return as(CAROL).commit(authorize(CAROL, { daysBefore }));
    };
    for (const autopay of [undefined, null, {}, { enabled: false, maxDaysBefore: 7 }, { enabled: 'true' }, { maxDaysBefore: 7 }]) {
      await setAutopay(autopay);
      refused(await make(2), `offered: ${JSON.stringify(autopay)}`);
    }
    for (const [maxDaysBefore, most] of [[7, 7], [undefined, 7], [null, 7], [0, 0], [30, 30], [60, 30]]) {
      await setAutopay({ enabled: true, ...(maxDaysBefore === undefined ? {} : { maxDaysBefore }) });
      allowed(await make(0), `0 of ${maxDaysBefore}`);
      allowed(await make(most), `${most} of ${maxDaysBefore}`);
      refused(await make(most + 1), `${most + 1} of ${maxDaysBefore}`);
    }
    for (const d of [-1, 2.5, dbl(2), '2', null]) refused(await make(d), `days ${JSON.stringify(d)}`);
    assert.ok(n > 20);
    await admin.commit(new Batch().delete(`finance_settings/${REGION}_tontines`));
    refused(await make(2), 'no settings document');
  });

  it('a pocket: the member\'s own, active, in the tontine\'s currency; the account named right', async () => {
    const other = `pkt_${BOB}_abcdefgh1`;
    const eur = `pkt_${CAROL}_euroeuro1`;
    const closed = `pkt_${CAROL}_closedcl1`;
    const half = `pkt_${CAROL}_halfclos1`;
    const frozen = `pkt_${CAROL}_frozenfr1`;
    await seed({
      ...pocketDocs(CAROL, PKT), ...pocketDocs(BOB, other), ...pocketDocs(CAROL, eur, 100, { currency: 'EUR' }), ...pocketDocs(CAROL, closed, 0, { status: 'closed' }),
      ...pocketDocs(CAROL, half, 0, { status: 'closed', accountStatus: 'active' }), ...pocketDocs(CAROL, frozen, 100, { accountStatus: 'frozen' }),
    });
    const from = (source) => as(CAROL).commit(authorize(CAROL, { source }));
    refused(await from(pocketSource(other)), 'someone else\'s pocket');
    refused(await from(pocketSource(eur)), 'a pocket in EUR');
    refused(await from(pocketSource(closed)), 'a closed pocket');
    refused(await from(pocketSource(half)), 'its name closed, its account open');
    refused(await from(pocketSource(frozen)), 'its account frozen');
    refused(await from(pocketSource(`pkt_${CAROL}_missing01`)), 'a pocket that does not exist');
    refused(await from(pocketSource(PKT, { accountId: `pocket_${other}` })), 'another account');
    refused(await from(pocketSource(PKT, { accountId: walletId(CAROL) })), 'a wallet as the pocket');
    refused(await from(pocketSource(PKT, { pocketName: 'x'.repeat(101) })), 'a name too long');
    refused(await from(pocketSource(PKT, { pocketName: null })), 'a null name');
    refused(await from(pocketSource(PKT, { balance: 1 })), 'another key');
    for (const k of ['pocketId', 'accountId', 'pocketName', 'type']) {
      const s = pocketSource();
      delete s[k];
      refused(await from(s), `without ${k}`);
    }
    refused(await from({ type: 'wallet', accountId: walletId(BOB) }), 'a wallet that names an account');
    refused(await from({ type: 'gateway' }), 'a gateway');
    refused(await from('wallet'), 'text');
    refused(await from(null), 'null');
    refused(await from({}), 'nothing');
    refused(await as(CAROL).commit(batchOf([
      create(doc(), fields(CAROL, { source: pocketSource() })),
      update(`wallet_pockets/${PKT}`, { status: 'closed', updatedAt: SERVER_TIME }), update(`financial_accounts/pocket_${PKT}`, { status: 'closed', updatedAt: SERVER_TIME }),
    ])), 'a pocket closed in the same batch');
    allowed(await from(pocketSource(PKT, { pocketName: 'x'.repeat(100) })), 'their own');
  });

  it('a tontine made before regions: one of the member\'s regions offering Finance', async () => {
    await seedOldTontine();
    refused(await as(CAROL).commit(authorize(CAROL, { regionId: '' })), 'no region');
    refused(await as(CAROL).commit(authorize(CAROL, { regionId: OTHER_REGION })), 'a region that is not theirs');
    refused(await as(CAROL).commit(authorize(CAROL, { regionId: OFF_REGION })), 'a region without Finance');
    allowed(await as(CAROL).commit(authorize()), 'their own');
  });
});

describe('F29: changing and stopping it', () => {
  beforeEach(async () => {
    await setUp();
    await setAutopay({ enabled: true, maxDaysBefore: 7 });
    await seedTontine();
    await seed({ [doc()]: stored(JOB) });
  });

  it('changed with a new consent; the job\'s fields stay', async () => {
    await seed(pocketDocs(CAROL, PKT));
    allowed(await as(CAROL).commit(change({ daysBefore: 5, source: pocketSource() })), 'days and account');
    const d = await read(doc());
    assert.deepEqual([d.daysBefore, d.source.accountId, d.lastResult, d.lastReason], [5, `pocket_${PKT}`, 'failed', 'insufficient_funds']);
    allowed(await as(CAROL).commit(batchOf([update(doc(), { daysBefore: 1, consentText: 'again', consentAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'the days alone, consented');
    allowed(await as(CAROL).commit(change()), 'back to the wallet');
    // Amount changed (the admin): a new authorization with the new amount.
    await seedTontine({ over: { contributionAmount: 6000 } });
    refused(await as(CAROL).commit(change()), 'the old amount');
    allowed(await as(CAROL).commit(change({ amount: 6000 })), 'the new amount');
    allowed(await as(CAROL).commit(stop()));
    allowed(await as(CAROL).commit(change({ amount: 6000 })), 'authorized again after a stop');
    assert.equal((await read(doc())).enabled, true);
  });

  it('never changed without a new consent, nor the fields that are not the member\'s', async () => {
    refused(await as(CAROL).commit(batchOf([update(doc(), { daysBefore: 5, updatedAt: SERVER_TIME })])), 'no new consent');
    refused(await as(CAROL).commit(batchOf([update(doc(), { daysBefore: 5, consentAt: SERVER_TIME })])), 'without updatedAt');
    refused(await as(CAROL).commit(change({ consentAt: later(-60000) })), 'a consent from the device\'s clock');
    refused(await as(CAROL).commit(change({ updatedAt: later(-60000) })), 'updatedAt from the device\'s clock');
    refused(await as(CAROL).commit(change({ consentText: '' })), 'no consent text');
    for (const k of Object.keys(JOB)) {
      const v = JOB[k] instanceof Date ? SERVER_TIME : 'x';
      refused(await as(CAROL).commit(change({ [k]: v })), `${k} with a change`);
      refused(await as(CAROL).commit(change({ [k]: DELETE })), `${k} removed`);
      refused(await as(CAROL).commit(stop({ [k]: v })), `${k} with a stop`);
      refused(await as(CAROL).commit(batchOf([update(doc(), { [k]: v, updatedAt: SERVER_TIME })])), `${k} alone`);
    }
    for (const [k, v] of [['id', 'x'], ['tontineId', 't2'], ['userId', BOB], ['createdAt', SERVER_TIME]]) {
      refused(await as(CAROL).commit(change({ [k]: v })), `${k} with a change`);
      refused(await as(CAROL).commit(stop({ [k]: v })), `${k} with a stop`);
    }
    refused(await as(CAROL).commit(change({ other: 1 })), 'a new field');
    refused(await as(CAROL).commit(change({ source: DELETE })), 'the account removed');
    refused(await as(CAROL).commit(authorize()), 'the whole document written again (the job\'s fields dropped)');
    refused(await as(CAROL).commit(change({ amount: 1000 })), 'another amount');
    refused(await as(CAROL).commit(change({ currency: 'EUR' })), 'another currency');
    refused(await as(CAROL).commit(change({ regionId: OTHER_REGION })), 'another region');
    refused(await as(CAROL).commit(change({ daysBefore: 8 })), 'too many days');
    refused(await as(CAROL).commit(change({ source: pocketSource(`pkt_${BOB}_abcdefgh1`) })), 'someone else\'s pocket');
    refused(await as(CAROL).commit(change({ enabled: 'yes' })), 'enabled as text');
    allowed(await as(CAROL).commit(change()), 'the same change whole');
  });

  it('changed only while it could be authorized; stopped whenever the member wants', async () => {
    const cases = [
      ['the setting off', () => setAutopay({ enabled: false })],
      ['no setting at all', () => admin.commit(new Batch().delete(`finance_settings/${REGION}_tontines`))],
      ['the tontine completed', () => seedTontine({ over: { status: 'completed' } })],
      ['removed', () => seedTontine({ over: { memberIds: [ALICE, BOB] }, statuses: { [CAROL]: 'removed' } })],
      ['restricted in the tontine', () => seedTontine({ statuses: { [CAROL]: 'restricted' } })],
      ['the tontine deleted', () => admin.commit(new Batch().delete(`tontines/${T}`))],
    ];
    for (const [what, make] of cases) {
      await setAutopay({ enabled: true, maxDaysBefore: 7 });
      await seedTontine();
      await seed({ [doc()]: stored(JOB) });
      await make();
      refused(await as(CAROL).commit(change({ daysBefore: 3 })), `a change, ${what}`);
      allowed(await as(CAROL).commit(stop()), `a stop, ${what}`);
      const d = await read(doc());
      assert.deepEqual([d.enabled, d.daysBefore, d.lastResult], [false, 2, 'failed']);
      refused(await as(CAROL).commit(change()), `authorized again, ${what}`);
    }
  });

  it('a stop is only that; by the member only; never deleted', async () => {
    refused(await as(CAROL).commit(batchOf([update(doc(), { enabled: false })])), 'without updatedAt');
    refused(await as(CAROL).commit(stop({ updatedAt: later(-60000) })), 'updatedAt from the device\'s clock');
    for (const extra of [{ daysBefore: 3 }, { amount: 1 }, { source: WALLET_SOURCE, consentText: 'x' }, { consentAt: SERVER_TIME }]) {
      refused(await as(CAROL).commit(stop(extra)), `a stop with ${Object.keys(extra)}`);
    }
    refused(await as(CAROL).commit(batchOf([update(doc(), { enabled: true, updatedAt: SERVER_TIME })])), 'on again without a consent');
    refused(await as(CAROL).commit(stop({ enabled: null })), 'null is not a stop');
    for (const uid of [ALICE, BOB, MALLORY]) {
      refused(await as(uid).commit(stop()), `stopped by ${uid}`);
      refused(await as(uid).commit(change()), `changed by ${uid}`);
      refused(await as(uid).commit(batchOf([{ path: doc(), op: 'delete' }])), `deleted by ${uid}`);
    }
    refused(await as(CAROL).commit(batchOf([{ path: doc(), op: 'delete' }])), 'deleted by the member');
    allowed(await as(CAROL).commit(stop()), 'stopped');
    allowed(await as(CAROL).commit(stop()), 'stopped again (another device)');
    refused(await as(CAROL).commit(batchOf([update(doc(), { enabled: true, updatedAt: SERVER_TIME })])), 'on again without a consent, once stopped');
    refused(await as(CAROL).commit(batchOf([{ path: doc(), op: 'delete' }])), 'deleted once stopped');
  });

  it('read by the member only (not the tontine\'s administrators), missing too', async () => {
    await seed({ [doc(BOB)]: stored({}, BOB) });
    allowed(await as(CAROL).get(doc()), 'own');
    for (const uid of [ALICE, BOB, MALLORY]) denied(await as(uid).get(doc()), uid);
    assert.equal((await as(CAROL).get(doc(CAROL, 'none'))).status, 404, 'missing reads as missing');
    const own = await as(CAROL).query('tontine_autopay', { where: [['userId', '==', CAROL]] });
    allowed(own, 'own list');
    assert.deepEqual(own.docs.map((d) => d.id), [`${T}_${CAROL}`]);
    allowed(await as(CAROL).query('tontine_autopay', { where: [['userId', '==', CAROL], ['enabled', '==', true]] }), 'own, enabled');
    denied(await as(CAROL).query('tontine_autopay', { where: [['userId', '==', BOB]] }), 'Bob\'s');
    denied(await as(ALICE).query('tontine_autopay', { where: [['tontineId', '==', T]] }), 'the administrator\'s list of the tontine');
    denied(await as(CAROL).query('tontine_autopay'), 'everybody\'s');
    denied(await as(null).get(doc()), 'signed out');
  });

  it('a pocket closed in the batch that stops the automatic payment using it', async () => {
    const closing = (balance) => {
      if (balance === 0) return [update(`financial_accounts/pocket_${PKT}`, { status: 'closed', updatedAt: SERVER_TIME }), update(`wallet_pockets/${PKT}`, { status: 'closed', updatedAt: SERVER_TIME })];
      const p = plan({ type: 'pocket_out', from: `pocket_${PKT}`, to: walletId(CAROL), amount: balance, userIds: [CAROL], sourceKind: 'wallet_pockets', sourceId: PKT, createdBy: CAROL });
      return [...patch(p.writes, `financial_accounts/pocket_${PKT}`, (d) => ({ ...d, status: 'closed' })), update(`wallet_pockets/${PKT}`, { status: 'closed', updatedAt: SERVER_TIME })];
    };
    for (const balance of [0, 20000]) {
      await seed({ ...pocketDocs(CAROL, PKT, balance), [doc()]: stored({ ...JOB, source: pocketSource() }), 'tontine_autopay/t2_carol': { ...stored({ source: pocketSource() }), id: 't2_carol', tontineId: 't2' } });
      allowed(await as(CAROL).commit(batchOf([...closing(balance), stopWrite(), stopWrite({}, 'tontine_autopay/t2_carol')])), `holding ${balance}, two tontines`);
      assert.deepEqual([(await read(`wallet_pockets/${PKT}`)).status, (await read(doc())).enabled, (await read('tontine_autopay/t2_carol')).enabled], ['closed', false, false]);
    }
    refused(await as(CAROL).commit(change({ source: pocketSource() })), 'the closed pocket authorized again');
  });
});

describe('F29: contributions and payouts beside the job', () => {
  beforeEach(async () => {
    await setUp();
    await setAutopay({ enabled: true, maxDaysBefore: 7 });
    await seedTontine();
    await seed({ ...pocketDocs(CAROL, PKT), ...pocketDocs(BOB, `pkt_${BOB}_abcdefgh1`) });
  });

  it('a member reads the contribution and the payout that do not exist yet (the app\'s transaction)', async () => {
    for (const uid of [ALICE, BOB, CAROL]) {
      assert.equal((await as(uid).get(`tontine_contributions/${T}_1_${uid}`)).status, 404, `${uid}'s contribution`);
      assert.equal((await as(uid).get(`tontine_payouts/${T}_1`)).status, 404, `the payout, by ${uid}`);
    }
    await jobPays(CAROL, { completes: true, collected: 15000 });
    const c = await as(CAROL).get(`tontine_contributions/${T}_1_${CAROL}`);
    assert.equal(c.data.autopay, true);
    allowed(await as(CAROL).get(`ledger_transactions/${c.data.txId}`), 'the job\'s posting');
    allowed(await as(BOB).get(`tontine_contributions/${T}_1_${CAROL}`), 'another member');
    allowed(await as(CAROL).get(`tontine_payouts/${T}_1`), 'the payout once made');
  });

  it('a client never writes autopay; a contribution is create-only', async () => {
    const id = `tontine_contributions/${T}_1_${CAROL}`;
    const c = contribute(CAROL);
    for (const v of [true, false, null]) refused(await as(CAROL).commit(batchOf(patch(c, id, (d) => ({ ...d, autopay: v })))), `autopay ${v}`);
    const txPath = c.find((w) => w.path.startsWith('ledger_transactions/')).path;
    refused(await as(CAROL).commit(batchOf(patch(c, txPath, (d) => ({ ...d, autopay: true })))), 'autopay on the posting');
    allowed(await as(CAROL).commit(batchOf(c)), 'paid by hand');
    refused(await as(CAROL).commit(batchOf([update(id, { autopay: true })])), 'autopay afterwards');
    refused(await as(CAROL).commit(batchOf(contribute(CAROL))), 'twice');
    refused(await as(CAROL).commit(batchOf([{ path: id, op: 'delete' }])), 'deleted');
  });

  it('paid by the job: the app cannot pay it again, the others still pay, and the cycle completes', async () => {
    await jobPays(CAROL);
    refused(await as(CAROL).commit(batchOf(contribute(CAROL))), 'Carol again, by hand');
    refused(await as(CAROL).commit(batchOf([update(`tontine_contributions/${T}_1_${CAROL}`, { autopay: false })])), 'autopay taken off');
    refused(await as(CAROL).commit(batchOf([update(doc(), { lastResult: 'failed', updatedAt: SERVER_TIME })])), 'the job\'s result rewritten');
    allowed(await as(BOB).commit(batchOf(contribute(BOB, { completes: true }))), 'Bob completes the cycle');
    const cycle = await read(`tontine_cycles/${T}_1`);
    assert.deepEqual([cycle.collectedAmount, cycle.status], [15000, 'payout_pending']);
    assert.equal((await read(`tontine_payouts/${T}_1`)).status, 'pending_approval');
  });

  it('a payout record that already exists is not sent again; without it the contribution passes', async () => {
    await jobPays(CAROL);
    await seed({ [`tontine_payouts/${T}_1`]: { id: `${T}_1`, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, beneficiaryUserId: BOB, amount: 15000, currency: 'XAF', status: 'pending_approval', createdAt: new Date() } });
    refused(await as(BOB).commit(batchOf(contribute(BOB, { completes: true }))), 'the payout written again');
    allowed(await as(BOB).commit(batchOf(contribute(BOB, { completes: true, payout: false }))), 'the contribution alone');
  });

  it('the cycle the job completed is paid out by an administrator, as always', async () => {
    await jobPays(CAROL, { completes: true, collected: 15000 });
    const p = plan({ type: 'tontine_payout', from: `tontine_${T}`, to: walletId(BOB), amount: 15000, userIds: [ALICE, BOB], sourceKind: 'tontine_payouts', sourceId: `${T}_1`, createdBy: ALICE });
    allowed(await as(ALICE).commit(batchOf([
      update(`tontine_payouts/${T}_1`, { status: 'paid', txId: p.txId, reference: p.reference, approvedBy: ALICE, approvedAt: SERVER_TIME, paidAt: SERVER_TIME }),
      ...p.writes,
      update(`tontine_cycles/${T}_1`, { status: 'paid', paidAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      update(`tontine_cycles/${T}_2`, { status: 'collecting', updatedAt: SERVER_TIME }),
      update(`tontines/${T}`, { currentCycle: 2, nextDueAt: later(60 * day), updatedAt: SERVER_TIME }),
    ])));
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 65000);
  });
});
