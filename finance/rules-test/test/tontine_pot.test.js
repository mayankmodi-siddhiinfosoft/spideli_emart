// F31 (APP-SPEC-F31-TONTINE-POT-DURATION-RESTART sections 3 and 6): a
// tontine's pot and duration (cycles paying 1, 2, 2 ... members), its
// restart, one payout per beneficiary, the cycle closed by its last payout,
// shared penalties. Batches are built as the app builds them (TontineWrites,
// FinanceLedger.plan); each test breaks one thing. A tontine without
// potAmount works as before (groups.test.js, and the last test here).

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, CAROL, DAVE, MALLORY, plan, batchOf, create, update, patch, without, read, later, day, dbl, inc,
  walletId, walletDoc, poolFields, baseDocs, regionSettings, SERVER_TIME, REGION, OTHER_REGION, WALLET, gateway, platformId,
} from '../lib/fixtures.js';
import { Batch, admin } from '../lib/firestore-rest.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const FRANK = 'frank';
const GINA = 'gina';
const HUGO = 'hugo';
const settings = baseDocs()[`finance_settings/${REGION}_tontines`];
const OFFERED = { pot: { enabled: true, maxCycles: 24 }, restart: { enabled: true } };
const setTontines = (extra) => seed(regionSettings(REGION, { tontines: { ...settings, ...extra } }));
const TWELVE = Array.from({ length: 12 }, (_, i) => `m${i + 1}`);
const people = () => {
  const docs = {};
  for (const uid of [FRANK, GINA, HUGO, ...TWELVE]) {
    docs[`users/${uid}`] = { id: uid, role: 'customer', active: true, firstName: uid, email: `${uid}@example.test`, wallet_amount: 0, regionIds: [REGION] };
    docs[`financial_accounts/${walletId(uid)}`] = walletDoc(uid, 'XAF', 50000);
  }
  return seed(docs);
};

/** n(k) = floor(m k / d) - floor(m (k - 1) / d): the members paid in each cycle, in payout order. */
function planOf(members, d) {
  const m = members.length;
  const out = [];
  let from = 0;
  for (let k = 1; k <= d; k++) {
    const n = Math.floor((m * k) / d) - Math.floor((m * (k - 1)) / d);
    out.push(members.slice(from, from + n));
    from += n;
  }
  return out;
}

// ---- the app's writes -------------------------------------------------------

/** TontineWrites.create of a group tontine; [terms]: the pot, the duration, a restart, whatever a test changes. */
function createTontine(uid, tid, terms = {}) {
  const defined = (d) => Object.fromEntries(Object.entries(d).filter(([, v]) => v !== undefined));
  return [
    create(`tontines/${tid}`, defined({
      id: tid, name: 'Club', description: '', rules: '', currency: 'XAF', contributionAmount: 3000, frequency: 'monthly', membersLimit: 5,
      payoutOrderMethod: 'fixed', startDate: new Date(), status: 'forming', type: 'group', adminIds: [uid], memberIds: [uid], currentCycle: 0,
      potAccountId: `tontine_${tid}`, commissionPercent: dbl(0), ...terms, createdBy: uid, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    })),
    create(`tontine_members/${tid}_${uid}`, { id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: SERVER_TIME, createdAt: SERVER_TIME }),
    create(`financial_accounts/tontine_${tid}`, { ...poolFields('tontine_pot', tid, 'XAF'), id: `tontine_${tid}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}
const POT = { potAmount: 9000, durationCycles: 3, contributionAmount: 3000 };

/** TontineWrites.invite, with the tontine's terms; [terms]: the copied pot and duration. */
const invite = (t, uid, terms = {}) => create(`tontine_members/${t.id}_${uid}`, {
  id: `${t.id}_${uid}`, tontineId: t.id, tontineName: t.name, userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: t.createdBy, invitedByName: t.createdBy,
  contributionAmount: t.contributionAmount, currency: t.currency, frequency: t.frequency, membersLimit: t.membersLimit, startDate: t.startDate, rules: t.rules,
  payoutOrderMethod: t.payoutOrderMethod, commissionPercent: dbl(0), ...terms, invitedAt: SERVER_TIME, createdAt: SERVER_TIME,
});

const T = 'tp';
const FIVE = [ALICE, BOB, CAROL, DAVE, FRANK];

/** A pot tontine of [members] (Alice created it), forming, before its start. */
function seedForming({ tid = T, members = FIVE, potAmount = 9000, durationCycles = 3, ...extra } = {}) {
  return seed({
    [`tontines/${tid}`]: { id: tid, name: 'Pot', currency: 'XAF', contributionAmount: potAmount / durationCycles, potAmount, durationCycles, frequency: 'monthly', membersLimit: Math.max(members.length, durationCycles), payoutOrderMethod: 'fixed', status: 'forming', type: 'group', adminIds: [ALICE], memberIds: members, currentCycle: 0, potAccountId: `tontine_${tid}`, createdBy: ALICE, createdAt: new Date(), ...extra },
  });
}

/** TontineWrites.start: active, cycle 1, the cycles of [plan] (beneficiaryUserIds, the first as beneficiaryUserId). */
function startBatch({ tid = T, members = FIVE, cycles, contribution = 3000 } = {}) {
  return [
    update(`tontines/${tid}`, { status: 'active', currentCycle: 1, nextDueAt: later(30 * day), startedAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ...cycles.map((b, i) => create(`tontine_cycles/${tid}_${i + 1}`, {
      id: `${tid}_${i + 1}`, tontineId: tid, number: i + 1, dueDate: later(30 * (i + 1) * day), beneficiaryUserId: b[0], beneficiaryUserIds: b,
      expectedAmount: contribution * members.length, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', createdAt: SERVER_TIME,
    })),
  ];
}

/**
 * A running pot tontine of [members] (Alice and Bob administer it), cycle
 * [current] collecting with [collected], the cycles before it paid; the pot
 * holds what the paid cycles left plus [collected].
 */
function seedRunning({ members = FIVE, potAmount = 9000, durationCycles = 3, current = 1, collected = 0, status = 'collecting', pot, commissionPercent, admins = [ALICE, BOB] } = {}) {
  const c = potAmount / durationCycles;
  const cycles = planOf(members, durationCycles);
  const paidBefore = cycles.slice(0, current - 1).reduce((s, b) => s + b.length, 0);
  const docs = {
    [`tontines/${T}`]: { id: T, name: 'Pot', currency: 'XAF', contributionAmount: c, potAmount, durationCycles, frequency: 'monthly', membersLimit: members.length, payoutOrderMethod: 'fixed', status: 'active', type: 'group', adminIds: admins, memberIds: members, currentCycle: current, potAccountId: `tontine_${T}`, ...(commissionPercent === undefined ? {} : { commissionPercent }), penaltyAmount: 500, penaltyGraceDays: 0, createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: pot ?? ((current - 1) * members.length * c - paidBefore * potAmount + collected), normalSide: 'credit', status: 'active', lastTxId: '' },
  };
  members.forEach((uid, i) => {
    docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: admins.includes(uid) ? 'admin' : 'member', status: 'active', payoutPosition: i + 1 };
  });
  cycles.forEach((b, i) => {
    const k = i + 1;
    docs[`tontine_cycles/${T}_${k}`] = {
      id: `${T}_${k}`, tontineId: T, number: k, beneficiaryUserId: b[0], beneficiaryUserIds: b, expectedAmount: c * members.length,
      collectedAmount: k < current ? c * members.length : k === current ? collected : 0, currency: 'XAF',
      status: k < current ? 'paid' : k === current ? status : 'upcoming', dueDate: later(30 * k * day),
    };
  });
  return seed(docs);
}

/** The payouts {cycleId}_{uid} as the completing contribution writes them, already there. */
function seedPayouts(k, statuses) {
  const docs = {};
  for (const [uid, status] of Object.entries(statuses)) {
    const id = `${T}_${k}_${uid}`;
    docs[`tontine_payouts/${id}`] = { id, tontineId: T, cycleId: `${T}_${k}`, cycleNumber: k, beneficiaryUserId: uid, amount: 9000, currency: 'XAF', status, createdAt: new Date() };
  }
  return seed(docs);
}

/**
 * TontineWrites.contribute (one transaction): the posting wallet -> pot, the
 * contribution, the cycle's counter; the contribution that completes it
 * opens one payout per beneficiary ({cycleId}_{uid}, the pot) or, without a
 * pot, {cycleId} of what was collected. [payouts]: what a test writes instead.
 */
async function contribute(uid, k, { payouts, funding = WALLET } = {}) {
  const cycleId = `${T}_${k}`;
  const cycle = await read(`tontine_cycles/${cycleId}`);
  const t = await read(`tontines/${T}`);
  const amount = t.contributionAmount;
  const id = `${cycleId}_${uid}`;
  const completes = cycle.collectedAmount + amount >= cycle.expectedAmount;
  const byWallet = funding.method === 'wallet';
  const p = plan({ type: 'tontine_contribution', from: byWallet ? walletId(uid) : platformId(), to: `tontine_${T}`, amount, userIds: [uid], sourceKind: 'tontine_contributions', sourceId: id, createdBy: uid, funding });
  const pay = payouts ?? (!completes ? []
    : cycle.beneficiaryUserIds ? cycle.beneficiaryUserIds.map((b) => ({ id: `${cycleId}_${b}`, b, amount: t.potAmount }))
      : [{ id: cycleId, b: cycle.beneficiaryUserId, amount: cycle.expectedAmount }]);
  return [
    create(`tontine_contributions/${id}`, { id, tontineId: T, cycleId, cycleNumber: k, userId: uid, amount, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, funding: byWallet ? 'wallet' : 'gateway', ...(byWallet ? {} : { gateway: funding }), paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
    ...p.writes,
    update(`tontine_cycles/${cycleId}`, { collectedAmount: inc(amount), ...(completes ? { status: 'payout_pending' } : {}), lastTxId: p.txId, updatedAt: SERVER_TIME }),
    ...pay.map((x) => create(`tontine_payouts/${x.id}`, { id: x.id, tontineId: T, cycleId, cycleNumber: k, beneficiaryUserId: x.b, amount: x.amount, currency: 'XAF', status: 'pending_approval', createdAt: SERVER_TIME })),
  ];
}

/**
 * TontineWrites.approvePayout (one transaction): the payout {cycleId}_{uid}
 * paid with its posting pot -> wallet, the gross the pot (F21: Spideli's
 * commission at the tontine's rate as a third line); with [close] (every
 * other payout of the cycle paid) the cycle paid and the next one opened, or
 * the tontine completed.
 */
async function approve(approver, k, uid, { close = false, gross, commission, id = `${T}_${k}_${uid}` } = {}) {
  const payout = await read(`tontine_payouts/${id}`);
  const t = await read(`tontines/${T}`);
  const pct = t.commissionPercent || 0;
  const g = gross ?? payout.amount;
  const com = commission ?? Math.min(Math.round((g * pct) / 100), g - 1);
  const next = await read(`tontine_cycles/${T}_${k + 1}`);
  const p = plan({ type: 'tontine_payout', from: `tontine_${T}`, to: walletId(uid), amount: g - com, fee: com, userIds: [uid], sourceKind: 'tontine_payouts', sourceId: id, createdBy: approver });
  return [
    ...p.writes,
    update(`tontine_payouts/${id}`, { status: 'paid', amount: g - com, grossAmount: g, commission: com, commissionPercent: pct, txId: p.txId, reference: p.reference, approvedBy: approver, approvedAt: SERVER_TIME, paidAt: SERVER_TIME }),
    ...(!close ? [] : [
      update(`tontine_cycles/${T}_${k}`, { status: 'paid', paidAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ...(next
        ? [update(`tontine_cycles/${T}_${k + 1}`, { status: 'collecting', updatedAt: SERVER_TIME }), update(`tontines/${T}`, { currentCycle: k + 1, nextDueAt: next.dueDate, updatedAt: SERVER_TIME })]
        : [update(`tontines/${T}`, { status: 'completed', completedAt: SERVER_TIME, updatedAt: SERVER_TIME })]),
    ]),
  ];
}

const bal = async (id) => (await read(`financial_accounts/${id}`)).balance;

describe('F31: creating a tontine with a pot and a duration', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines(OFFERED);
  });

  it('9,000 in 3 cycles: 3,000 each; 10,000 / 3 refused; both fields or neither', async () => {
    const make = (n, terms) => as(ALICE).commit(batchOf(createTontine(ALICE, n, terms)));
    allowed(await make('a1', POT), '9,000 / 3 = 3,000');
    const t = await read('tontines/a1');
    assert.deepEqual([t.potAmount, t.durationCycles, t.contributionAmount], [9000, 3, 3000]);
    refused(await make('a2', { potAmount: 10000, durationCycles: 3, contributionAmount: 3333 }), '10,000 / 3 rounded down');
    refused(await make('a3', { potAmount: 10000, durationCycles: 3, contributionAmount: 3334 }), '10,000 / 3 rounded up');
    refused(await make('a4', { ...POT, contributionAmount: 4500 }), 'a contribution that is not pot / duration');
    refused(await make('a5', { potAmount: 9000 }), 'the pot without a duration');
    refused(await make('a6', { durationCycles: 3 }), 'a duration without a pot');
    refused(await make('a7', { ...POT, potAmount: dbl(9000) }), 'the pot as a double');
    refused(await make('a8', { ...POT, durationCycles: dbl(3) }), 'the duration as a double');
    refused(await make('a9', { ...POT, potAmount: '9000' }), 'the pot as text');
    refused(await make('a10', { potAmount: 0, durationCycles: 0, contributionAmount: 3000 }), 'zero');
    refused(await make('a11', { potAmount: -9000, durationCycles: -3, contributionAmount: 3000 }), 'negative');
    refused(await make('a12', { ...POT, potAmount: null, durationCycles: null }), 'null');
    refused(await make('a13', { potAmount: 2700, durationCycles: 3, contributionAmount: 900 }), 'a contribution below the region\'s minimum');
    allowed(await make('a14'), 'neither: a tontine as before');
  });

  it('membersLimit at least the duration; pot.maxCycles when set', async () => {
    const make = (n, terms) => as(ALICE).commit(batchOf(createTontine(ALICE, n, terms)));
    refused(await make('b1', { ...POT, membersLimit: 2 }), 'fewer members than cycles');
    allowed(await make('b2', { ...POT, membersLimit: 3 }), 'as many');
    await setTontines({ pot: { enabled: true, maxCycles: 4 }, restart: { enabled: true } });
    refused(await make('b3', { potAmount: 5000, durationCycles: 5, contributionAmount: 1000 }), '5 cycles, at most 4');
    allowed(await make('b4', { potAmount: 4000, durationCycles: 4, contributionAmount: 1000 }), '4 cycles');
    await setTontines({ pot: { enabled: true } });
    allowed(await make('b5', { potAmount: 10000, durationCycles: 10, contributionAmount: 1000, membersLimit: 10 }), 'no maxCycles: no limit');
  });

  it('the pot is not offered (off, missing, null): only a tontine as before', async () => {
    const make = (n, terms) => as(ALICE).commit(batchOf(createTontine(ALICE, n, terms)));
    for (const [n, extra] of [['c1', { pot: { enabled: false, maxCycles: 24 } }], ['c2', {}], ['c3', { pot: null }], ['c4', { pot: { maxCycles: 24 } }]]) {
      await seed({ [`finance_settings/${REGION}_tontines`]: { ...settings, ...extra, regionId: REGION, module: 'tontines' } });
      refused(await make(`${n}x`, POT), `a pot while not offered (${n})`);
      allowed(await make(`${n}y`), `without (${n})`);
    }
  });

  it('nobody changes the pot, the duration, the contribution or the restart afterwards', async () => {
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'd1', POT))));
    await seedRunning();
    for (const tid of ['d1', T]) {
      for (const change of [{ potAmount: 12000 }, { durationCycles: 4 }, { contributionAmount: 4000 }, { previousTontineId: 'x1' }, { round: 2 }]) {
        refused(await as(ALICE).commit(batchOf([update(`tontines/${tid}`, { ...change, updatedAt: SERVER_TIME })])), `${tid} ${Object.keys(change)}`);
      }
    }
  });

  it('an invitation carries the pot and the duration, the tontine\'s; a restart\'s its previous tontine and round', async () => {
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'e1', POT))));
    const t = await read('tontines/e1');
    refused(await as(ALICE).commit(batchOf([invite(t, BOB, { potAmount: 12000, durationCycles: 3 })])), 'another pot');
    refused(await as(ALICE).commit(batchOf([invite(t, BOB, { potAmount: 9000, durationCycles: 4 })])), 'another duration');
    allowed(await as(ALICE).commit(batchOf([invite(t, BOB, { potAmount: 9000, durationCycles: 3 })])), 'copied');
    refused(await as(ALICE).commit(batchOf([invite(t, CAROL)])), 'not copied (an older app): the invitee would not see them');
    refused(await as(ALICE).commit(batchOf([invite(t, CAROL, { potAmount: 9000 })])), 'the pot without the duration');
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'e2'))));
    refused(await as(ALICE).commit(batchOf([invite(await read('tontines/e2'), BOB, { potAmount: 9000, durationCycles: 3 })])), 'a pot the tontine does not have');
    allowed(await as(ALICE).commit(batchOf([invite(await read('tontines/e2'), BOB)])), 'no pot: as before');
    await seed({ 'tontines/e0': { id: 'e0', name: 'Old', currency: 'XAF', contributionAmount: 3000, membersLimit: 5, status: 'completed', type: 'group', adminIds: [ALICE], memberIds: [ALICE, BOB], createdBy: ALICE, createdAt: new Date() } });
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'e0_r2', { ...POT, previousTontineId: 'e0', round: 2 }))));
    const r = await read('tontines/e0_r2');
    const both = { potAmount: 9000, durationCycles: 3 };
    refused(await as(ALICE).commit(batchOf([invite(r, BOB, both)])), 'a restart\'s invitation without its previous tontine');
    refused(await as(ALICE).commit(batchOf([invite(r, BOB, { ...both, previousTontineId: 'e0', round: 3 })])), 'another round');
    allowed(await as(ALICE).commit(batchOf([invite(r, BOB, { ...both, previousTontineId: 'e0', round: 2 })])));
  });
});

describe('F31: restarting a completed tontine', () => {
  const OLD = 'old1';
  const old = (extra = {}, id = OLD) => ({ [`tontines/${id}`]: { id, name: 'Old', currency: 'XAF', contributionAmount: 3000, potAmount: 9000, durationCycles: 3, membersLimit: 5, status: 'completed', type: 'group', adminIds: [ALICE], memberIds: FIVE, currentCycle: 3, createdBy: ALICE, createdAt: new Date(), ...extra } });
  /** TontineWrites.restart: the new tontine's id is {previousTontineId}_r{round}. */
  const restart = (terms = {}, uid = ALICE, tid) => {
    const t = { ...POT, previousTontineId: OLD, round: 2, ...terms };
    return as(uid).commit(batchOf(createTontine(uid, tid ?? `${t.previousTontineId ?? 'none'}_r${t.round ?? 'x'}`, t)));
  };

  beforeEach(async () => {
    await setUp();
    await setTontines(OFFERED);
    await seed({ ...old(), ...old({}, 'old2'), ...old({}, 'old3'), ...old({ round: 2 }, 'old4') });
  });

  it('by its creator, once: old1_r2, forming, round 2 (3 after a round 2); the old one unchanged', async () => {
    const before = await read(`tontines/${OLD}`);
    refused(await restart({}, ALICE, 'fresh_id'), 'another id than old1_r2');
    allowed(await restart(), 'round 2');
    const t = await read(`tontines/${OLD}_r2`);
    assert.deepEqual([t.status, t.previousTontineId, t.round], ['forming', OLD, 2]);
    assert.deepEqual(await read(`tontines/${OLD}`), before);
    refused(await restart(), 'a second restart of the same tontine');
    refused(await restart({ potAmount: 12000, contributionAmount: 4000 }), 'a second restart with other terms');
    allowed(await restart({ previousTontineId: 'old2', potAmount: 12000, contributionAmount: 4000 }), 'another pot');
    allowed(await restart({ previousTontineId: 'old3', potAmount: undefined, durationCycles: undefined }), 'without a pot');
    refused(await restart({ previousTontineId: 'old4' }), 'round 2 after a round 2');
    allowed(await restart({ previousTontineId: 'old4', round: 3 }), 'round 3');
    refused(await restart({ previousTontineId: 'old4_r3', round: 4 }), 'the restart of a restart still forming');
    await seed(old({ round: 3, previousTontineId: 'old4' }, 'old4_r3'));
    allowed(await restart({ previousTontineId: 'old4_r3', round: 4 }), 'once it is completed: old4_r3_r4');
  });

  it('refused: wrong round, half the fields, not completed, not its creator, missing, another currency, region, type or sponsor', async () => {
    refused(await restart({ round: 3 }, ALICE, `${OLD}_r2`), 'round 3 under the id of round 2');
    refused(await restart({ round: 1 }), 'round 1');
    refused(await restart({ round: undefined }, ALICE, `${OLD}_r2`), 'no round');
    refused(await restart({ previousTontineId: undefined }, ALICE, `${OLD}_r2`), 'a round without a previous tontine');
    refused(await restart({ round: dbl(2) }, ALICE, `${OLD}_r2`), 'round as a double');
    refused(await restart({ previousTontineId: 'nope' }), 'a tontine that does not exist');
    refused(await restart({}, BOB), 'not its creator (a member)');
    await seed(old({ status: 'active' }));
    refused(await restart(), 'still running');
    await seed(old({ currency: 'EUR' }));
    refused(await restart(), 'another currency');
    await seed(old({ regionId: OTHER_REGION }));
    refused(await restart(), 'another region');
    await seed(old({ type: 'association', sponsorId: ALICE }));
    refused(await restart(), 'another type and sponsor');
    allowed(await restart({ type: 'association', sponsorId: ALICE }), 'the same type and sponsor');
  });

  it('only when restart.enabled', async () => {
    for (const r of [{ enabled: false }, null, {}]) {
      await setTontines({ pot: { enabled: true }, restart: r });
      refused(await restart(), `restart ${JSON.stringify(r)}`);
    }
  });
});

describe('F31: starting a tontine with a pot', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines(OFFERED);
    await people();
  });

  it('5 members, 3 cycles: 1, 2, 2', async () => {
    await seedForming();
    const cycles = planOf(FIVE, 3);
    assert.deepEqual(cycles.map((b) => b.length), [1, 2, 2]);
    allowed(await as(ALICE).commit(batchOf(startBatch({ cycles }))));
    const c2 = await read(`tontine_cycles/${T}_2`);
    assert.deepEqual([c2.beneficiaryUserIds, c2.beneficiaryUserId, c2.expectedAmount, c2.status], [[BOB, CAROL], BOB, 15000, 'upcoming']);
    assert.equal((await read(`tontines/${T}`)).currentCycle, 1);
    // Written at the start only.
    refused(await as(ALICE).commit(batchOf([update(`tontine_cycles/${T}_2`, { beneficiaryUserIds: [CAROL, BOB], beneficiaryUserId: CAROL, updatedAt: SERVER_TIME })])), 'the plan changed afterwards');
    refused(await as(ALICE).commit(batchOf([update(`tontine_cycles/${T}_3`, { beneficiaryUserIds: [DAVE], updatedAt: SERVER_TIME })])), 'a beneficiary removed');
    refused(await as(ALICE).commit(batchOf([create(`tontine_cycles/${T}_4`, { id: `${T}_4`, tontineId: T, number: 4, beneficiaryUserId: ALICE, beneficiaryUserIds: [ALICE], expectedAmount: 15000, collectedAmount: 0, currency: 'XAF', status: 'upcoming', createdAt: SERVER_TIME })])), 'a cycle after the start');
  });

  it('18 members in 12 cycles: 1, 2, 1, 2 ...; 7 in 7: one each', async () => {
    assert.deepEqual(planOf(Array.from({ length: 18 }, (_, i) => i), 12).map((b) => b.length), [1, 2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 2]);
    assert.deepEqual(planOf(Array.from({ length: 20 }, (_, i) => i), 12).map((b) => b.length), [1, 2, 2, 1, 2, 2, 1, 2, 2, 1, 2, 2]);
    const seven = [ALICE, BOB, CAROL, DAVE, FRANK, GINA, HUGO];
    await seedForming({ members: seven, potAmount: 7000, durationCycles: 7 });
    allowed(await as(ALICE).commit(batchOf(startBatch({ members: seven, cycles: planOf(seven, 7), contribution: 1000 }))));
  });

  it('a random start: the positions drawn, startDate and the cycles in one batch', async () => {
    await seedForming({ payoutOrderMethod: 'random' });
    const order = [CAROL, ALICE, FRANK, BOB, DAVE];
    const members = {};
    order.forEach((uid, i) => { members[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: uid === ALICE ? 'admin' : 'member', status: 'active' }; });
    await seed(members);
    const start = [
      ...order.map((uid, i) => update(`tontine_members/${T}_${uid}`, { payoutPosition: i + 1 })),
      ...patch(startBatch({ cycles: planOf(order, 3) }), `tontines/${T}`, (d) => ({ ...d, startDate: new Date() })),
    ];
    refused(await as(ALICE).commit(batchOf(start.slice(0, 5))), 'the positions without the start');
    refused(await as(ALICE).commit(batchOf(patch(start, `tontine_cycles/${T}_3`, (d) => ({ ...d, beneficiaryUserIds: [BOB, DAVE, ALICE] })))), 'cycle 3 of 3');
    allowed(await as(ALICE).commit(batchOf(start)));
    assert.deepEqual([(await read(`tontine_members/${T}_${CAROL}`)).payoutPosition, (await read(`tontine_cycles/${T}_1`)).beneficiaryUserIds, (await read(`tontine_cycles/${T}_3`)).beneficiaryUserIds], [1, [CAROL], [BOB, DAVE]]);
  });

  it('refused: fewer members than cycles', async () => {
    await seedForming({ members: [ALICE, BOB] });
    refused(await as(ALICE).commit(batchOf(startBatch({ members: [ALICE, BOB], cycles: [[ALICE], [BOB], [ALICE]] }))), '2 members, 3 cycles');
    refused(await as(ALICE).commit(batchOf(startBatch({ members: [ALICE, BOB], cycles: [[ALICE], [BOB]] }))), '2 members, 2 of the 3 cycles');
  });

  it('refused: a wrong plan', async () => {
    await seedForming();
    const start = (cycles, fix = (w) => w) => as(ALICE).commit(batchOf(fix(startBatch({ cycles }))));
    refused(await start([[ALICE, BOB], [CAROL, DAVE], [FRANK]]), '2, 2, 1');
    refused(await start([[ALICE], [BOB], [CAROL, DAVE, FRANK]]), '1, 1, 3');
    refused(await start([[ALICE], [BOB, CAROL], [DAVE, DAVE]]), 'a member twice in a cycle');
    refused(await start([[ALICE], [BOB, CAROL], [DAVE, MALLORY]]), 'not a member');
    refused(await start([[ALICE], [BOB, CAROL]]), 'cycle 3 missing');
    refused(await start([[ALICE], [BOB, CAROL], [DAVE, FRANK], [ALICE]]), 'a fourth cycle');
    refused(await start(planOf(FIVE, 3), (w) => patch(w, `tontine_cycles/${T}_2`, (d) => ({ ...d, beneficiaryUserId: CAROL }))), 'beneficiaryUserId not the first');
    refused(await start(planOf(FIVE, 3), (w) => patch(w, `tontine_cycles/${T}_2`, ({ beneficiaryUserIds, ...d }) => d)), 'no beneficiaryUserIds');
    refused(await start(planOf(FIVE, 3), (w) => patch(w, `tontine_cycles/${T}_2`, (d) => ({ ...d, beneficiaryUserIds: BOB }))), 'not a list');
    refused(await start(planOf(FIVE, 3), (w) => patch(w, `tontine_cycles/${T}_2`, (d) => ({ ...d, expectedAmount: 9000 }))), 'expectedAmount the pot');
    allowed(await start(planOf(FIVE, 3)), 'the plan');
  });

  it('at most 6 beneficiaries in a cycle (the reads that close it)', async () => {
    const seven = [ALICE, BOB, CAROL, DAVE, FRANK, GINA, HUGO];
    await setTontines({ pot: { enabled: true }, restart: { enabled: true } });
    await seedForming({ members: seven, potAmount: 7000, durationCycles: 1 });
    refused(await as(ALICE).commit(batchOf(startBatch({ members: seven, cycles: planOf(seven, 1), contribution: 7000 }))), '7 in one cycle');
    await seedForming({ members: seven.slice(0, 6), potAmount: 7000, durationCycles: 1 });
    allowed(await as(ALICE).commit(batchOf(startBatch({ members: seven.slice(0, 6), cycles: planOf(seven.slice(0, 6), 1), contribution: 7000 }))), '6 in one cycle');
  });

  it('a tontine without a pot: one cycle per member, never beneficiaryUserIds', async () => {
    await seed({ [`tontines/${T}`]: { id: T, name: 'Old', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 3, payoutOrderMethod: 'fixed', status: 'forming', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], currentCycle: 0, createdBy: ALICE, createdAt: new Date() } });
    const cycles = [[ALICE], [BOB], [CAROL]];
    refused(await as(ALICE).commit(batchOf(startBatch({ members: [ALICE, BOB, CAROL], cycles, contribution: 5000 }))), 'beneficiaryUserIds on an older tontine');
    const plain = startBatch({ members: [ALICE, BOB, CAROL], cycles, contribution: 5000 }).map((w) => (w.path.startsWith('tontine_cycles/') ? { ...w, data: (({ beneficiaryUserIds, ...d }) => d)(w.data) } : w));
    allowed(await as(ALICE).commit(batchOf(plain)), 'as before');
  });
});

describe('F31: contributions and payouts', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines(OFFERED);
    await people();
  });

  it('cycle 1: four pay, no payout; the fifth opens one payout of 9,000; the fund keeps 6,000', async () => {
    await seedRunning({ current: 1, collected: 0 });
    for (const uid of [ALICE, BOB, CAROL, DAVE]) allowed(await as(uid).commit(batchOf(await contribute(uid, 1))), uid);
    refused(await as(FRANK).commit(batchOf(await contribute(FRANK, 1, { payouts: [{ id: `${T}_1`, b: ALICE, amount: 15000 }] }))), 'the older id and amount');
    refused(await as(FRANK).commit(batchOf(await contribute(FRANK, 1, { payouts: [{ id: `${T}_1_${ALICE}`, b: ALICE, amount: 15000 }] }))), 'what was collected');
    refused(await as(FRANK).commit(batchOf(await contribute(FRANK, 1, { payouts: [{ id: `${T}_1_${BOB}`, b: BOB, amount: 9000 }] }))), 'not a beneficiary of the cycle');
    refused(await as(FRANK).commit(batchOf(await contribute(FRANK, 1, { payouts: [{ id: `${T}_1_${BOB}`, b: ALICE, amount: 9000 }] }))), 'id and beneficiary differ');
    refused(await as(FRANK).commit(batchOf(await contribute(FRANK, 1, { payouts: [] }))), 'completing without its payout (the pot would stay locked)');
    allowed(await as(FRANK).commit(batchOf(await contribute(FRANK, 1))));
    assert.deepEqual([(await read(`tontine_payouts/${T}_1_${ALICE}`)).amount, (await read(`tontine_cycles/${T}_1`)).status], [9000, 'payout_pending']);
    allowed(await as(BOB).commit(batchOf(await approve(BOB, 1, ALICE, { close: true }))), 'one beneficiary: the cycle closes, cycle 2 opens');
    assert.equal(await bal(`tontine_${T}`), 6000);
    assert.deepEqual([(await read(`tontine_cycles/${T}_2`)).status, (await read(`tontines/${T}`)).currentCycle], ['collecting', 2]);
  });

  it('the contribution completing cycle 2 opens two payouts; a payout outside it is refused', async () => {
    await seedRunning({ current: 2, collected: 12000 });
    const id = `${T}_2_${BOB}`;
    refused(await as(MALLORY).commit(batchOf([create(`tontine_payouts/${id}`, { id, tontineId: T, cycleId: `${T}_2`, cycleNumber: 2, beneficiaryUserId: BOB, amount: 9000, currency: 'XAF', status: 'pending_approval', createdAt: SERVER_TIME })])), 'a payout alone');
    refused(await as(FRANK).commit(batchOf(await contribute(FRANK, 2, { payouts: [{ id: `${T}_2_${BOB}`, b: BOB, amount: 9000 }] }))), 'one of the two payouts');
    allowed(await as(FRANK).commit(batchOf(await contribute(FRANK, 2))));
    for (const uid of [BOB, CAROL]) {
      const p = await read(`tontine_payouts/${T}_2_${uid}`);
      assert.deepEqual([p.amount, p.beneficiaryUserId, p.status, p.cycleId, p.cycleNumber], [9000, uid, 'pending_approval', `${T}_2`, 2]);
    }
    assert.equal(await bal(`tontine_${T}`), 6000 + 15000);
  });

  it('approving the first of two keeps the cycle payout_pending; the second closes it and opens cycle 3', async () => {
    await seedRunning({ current: 2, collected: 15000, status: 'payout_pending' });
    await seedPayouts(2, { [BOB]: 'pending_approval', [CAROL]: 'pending_approval' });
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB, { close: true }))), 'closing with Carol\'s still pending');
    refused(await as(BOB).commit(batchOf(await approve(BOB, 2, BOB))), 'Bob approving his own');
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB, { gross: 15000 }))), 'the gross what was collected');
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, DAVE, { id: `${T}_2_${BOB}` }))), 'to another wallet');
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB))), 'Bob\'s');
    assert.equal((await read(`tontine_cycles/${T}_2`)).status, 'payout_pending');
    assert.deepEqual([await bal(`tontine_${T}`), await bal(walletId(BOB))], [12000, 59000]);
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB))), 'Bob\'s again');
    refused(await as(ALICE).commit(batchOf([update(`tontine_cycles/${T}_3`, { status: 'collecting', updatedAt: SERVER_TIME }), update(`tontines/${T}`, { currentCycle: 3, updatedAt: SERVER_TIME })])), 'cycle 3 before cycle 2 is paid');
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, CAROL))), 'Carol\'s, the last, leaving the cycle open');
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 2, CAROL, { close: true }))), 'Carol\'s, the last');
    assert.deepEqual([(await read(`tontine_cycles/${T}_2`)).status, (await read(`tontine_cycles/${T}_3`)).status, (await read(`tontines/${T}`)).currentCycle], ['paid', 'collecting', 3]);
    assert.equal(await bal(`tontine_${T}`), 3000);
  });

  it('the last cycle: its last payout completes the tontine; the fund ends at 0', async () => {
    await seedRunning({ current: 3, collected: 15000, status: 'payout_pending' });
    await seedPayouts(3, { [DAVE]: 'paid', [FRANK]: 'pending_approval' });
    await seed({ [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 9000, normalSide: 'credit', status: 'active', lastTxId: '' } });
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 3, FRANK))), 'the last payout without closing');
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 3, FRANK, { close: true }))));
    assert.deepEqual([(await read(`tontines/${T}`)).status, await bal(`tontine_${T}`)], ['completed', 0]);
  });

  it('the pot account never goes below 0', async () => {
    await seedRunning({ current: 2, collected: 15000, status: 'payout_pending', pot: 5000 });
    await seedPayouts(2, { [BOB]: 'pending_approval', [CAROL]: 'pending_approval' });
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB))), '9,000 from 5,000');
  });

  it('Spideli\'s commission on each payout, on the pot', async () => {
    await seedRunning({ current: 2, collected: 15000, status: 'payout_pending', commissionPercent: 2 });
    await seedPayouts(2, { [BOB]: 'pending_approval', [CAROL]: 'pending_approval' });
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB, { commission: 300 }))), 'the commission on what was collected');
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB, { commission: 0 }))), 'no commission');
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 2, BOB))));
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 2, CAROL, { close: true }))));
    for (const uid of [BOB, CAROL]) {
      const p = await read(`tontine_payouts/${T}_2_${uid}`);
      assert.deepEqual([p.amount, p.grossAmount, p.commission, p.commissionPercent], [8820, 9000, 180, 2]);
    }
    assert.deepEqual([await bal('platform_XAF'), await bal(walletId(BOB)), await bal(walletId(CAROL)), await bal(`tontine_${T}`)], [360, 58820, 58820, 3000]);
  });

  it('a cycle of 6 beneficiaries closes with its 6th payout', async () => {
    const six = [ALICE, BOB, CAROL, DAVE, FRANK, GINA];
    await seedRunning({ members: six, potAmount: 6000, durationCycles: 1, current: 1, collected: 36000, status: 'payout_pending', pot: 6000 });
    const docs = {};
    for (const uid of six) {
      const id = `${T}_1_${uid}`;
      docs[`tontine_payouts/${id}`] = { id, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, beneficiaryUserId: uid, amount: 6000, currency: 'XAF', status: uid === GINA ? 'pending_approval' : 'paid', createdAt: new Date() };
    }
    await seed(docs);
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 1, GINA, { close: true }))));
    assert.deepEqual([(await read(`tontines/${T}`)).status, await bal(`tontine_${T}`)], ['completed', 0]);
  });

  it('the contribution completing a cycle of 6 creates its 6 payouts (by wallet, by a gateway)', async () => {
    for (const [who, funding] of [['m12', WALLET], ['m11', gateway()]]) {
      await seedRunning({ members: TWELVE, potAmount: 12000, durationCycles: 2, current: 1, collected: 11 * 6000, admins: [ALICE] });
      const c1 = await read(`tontine_cycles/${T}_1`);
      assert.deepEqual(c1.beneficiaryUserIds, TWELVE.slice(0, 6));
      refused(await as(who).commit(batchOf(await contribute(who, 1, { funding, payouts: TWELVE.slice(0, 5).map((b) => ({ id: `${T}_1_${b}`, b, amount: 12000 })) }))), `5 of the 6 payouts (${funding.method})`);
      allowed(await as(who).commit(batchOf(await contribute(who, 1, { funding }))), funding.method);
      for (const b of TWELVE.slice(0, 6)) assert.equal((await read(`tontine_payouts/${T}_1_${b}`)).status, 'pending_approval');
      const del = new Batch();
      for (const b of TWELVE.slice(0, 6)) del.delete(`tontine_payouts/${T}_1_${b}`);
      assert.ok((await admin.commit(del)).ok);
    }
  });

  it('the heaviest approval: the 6th payout, with commission, closes the cycle, opens the next, moves the tontine on', async () => {
    await seedRunning({ members: TWELVE, potAmount: 12000, durationCycles: 2, current: 1, collected: 72000, status: 'payout_pending', pot: 12000, commissionPercent: 2, admins: [ALICE] });
    const docs = {};
    for (const uid of TWELVE.slice(0, 6)) {
      const id = `${T}_1_${uid}`;
      docs[`tontine_payouts/${id}`] = { id, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, beneficiaryUserId: uid, amount: 12000, currency: 'XAF', status: uid === 'm6' ? 'pending_approval' : 'paid', createdAt: new Date() };
    }
    await seed(docs);
    refused(await as(ALICE).commit(batchOf(await approve(ALICE, 1, 'm6'))), 'without closing');
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 1, 'm6', { close: true }))));
    assert.deepEqual([(await read(`tontine_cycles/${T}_1`)).status, (await read(`tontine_cycles/${T}_2`)).status, (await read(`tontines/${T}`)).currentCycle], ['paid', 'collecting', 2]);
    assert.deepEqual([await bal('platform_XAF'), await bal(walletId('m6')), await bal(`tontine_${T}`)], [240, 50000 + 11760, 0]);
  });

  it('every member reads the pot account (the fund); a stranger does not', async () => {
    await seedRunning({ current: 2, collected: 0 });
    allowed(await as(DAVE).get(`financial_accounts/tontine_${T}`), 'a member who is not an administrator');
    refused(await as(MALLORY).get(`financial_accounts/tontine_${T}`), 'a stranger');
  });
});

describe('F31: a late penalty shared between the beneficiaries', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines(OFFERED);
    await people();
    await seedRunning({ current: 2, collected: 12000 });
    const docs = {};
    for (const b of [BOB, CAROL]) {
      const id = `${T}_2_${DAVE}_${b}`;
      docs[`tontine_penalties/${id}`] = { id, tontineId: T, tontineName: 'Pot', cycleId: `${T}_2`, cycleNumber: 2, userId: DAVE, beneficiaryUserId: b, regionId: REGION, currency: 'XAF', amount: 250, status: 'owed', dueDate: later(-3 * day), createdAt: new Date() };
    }
    await seed(docs);
  });

  /** TontineWrites.payPenalty (F23), unchanged: one per share. */
  function payPenalty(b, { to = walletId(b), amount = 250 } = {}) {
    const id = `${T}_2_${DAVE}_${b}`;
    const l = plan({ type: 'tontine_penalty', from: walletId(DAVE), to, amount, userIds: [DAVE, b], sourceKind: 'tontine_penalties', sourceId: id, createdBy: DAVE, description: 'Tontine penalty: Pot #2' });
    const writes = patch(l.writes, `ledger_transactions/${l.txId}`, ({ funding, ...d }) => ({ ...d, regionId: REGION, createdBy: `user:${DAVE}` }));
    return [...writes, update(`tontine_penalties/${id}`, { status: 'paid', txId: l.txId, reference: l.reference, paidAt: SERVER_TIME })];
  }

  it('Dave pays each share of 250 to its beneficiary', async () => {
    refused(await as(DAVE).commit(batchOf(payPenalty(BOB, { to: walletId(CAROL) }))), 'Bob\'s share to Carol');
    refused(await as(DAVE).commit(batchOf(payPenalty(BOB, { amount: 500 }))), 'the whole penalty to Bob');
    allowed(await as(DAVE).commit(batchOf(payPenalty(BOB))));
    allowed(await as(DAVE).commit(batchOf(payPenalty(CAROL))));
    assert.deepEqual([await bal(walletId(DAVE)), await bal(walletId(BOB)), await bal(walletId(CAROL)), await bal(`tontine_${T}`)], [49500, 50250, 50250, 6000 + 12000]);
    refused(await as(DAVE).commit(batchOf(payPenalty(CAROL))), 'paid already');
    allowed(await as(BOB).get(`tontine_penalties/${T}_2_${DAVE}_${BOB}`), 'its beneficiary reads it');
  });
});

describe('F31: a tontine without a pot, as before', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines(OFFERED);
    const members = [ALICE, BOB, CAROL];
    const docs = {
      [`tontines/${T}`]: { id: T, name: 'Family', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active', adminIds: [ALICE, BOB], memberIds: members, currentCycle: 1, potAccountId: `tontine_${T}`, createdBy: ALICE, createdAt: new Date() },
      [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 10000, normalSide: 'credit', status: 'active', lastTxId: '' },
    };
    members.forEach((uid, i) => {
      docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: 'member', status: 'active', payoutPosition: i + 1 };
      docs[`tontine_cycles/${T}_${i + 1}`] = { id: `${T}_${i + 1}`, tontineId: T, number: i + 1, beneficiaryUserId: [BOB, ALICE, CAROL][i], expectedAmount: 15000, collectedAmount: i === 0 ? 10000 : 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) };
    });
    await seed(docs);
  });

  it('one payout {cycleId} of everything collected, paid whole to its one beneficiary', async () => {
    refused(await as(CAROL).commit(batchOf(await contribute(CAROL, 1, { payouts: [{ id: `${T}_1_${BOB}`, b: BOB, amount: 15000 }] }))), 'the pot form');
    refused(await as(CAROL).commit(batchOf(await contribute(CAROL, 1, { payouts: [{ id: `${T}_1`, b: BOB, amount: 9000 }] }))), 'less than collected');
    allowed(await as(CAROL).commit(batchOf(await contribute(CAROL, 1))));
    assert.equal((await read(`tontine_payouts/${T}_1`)).amount, 15000);
    allowed(await as(ALICE).commit(batchOf(await approve(ALICE, 1, BOB, { id: `${T}_1`, close: true }))));
    assert.deepEqual([await bal(walletId(BOB)), (await read(`tontine_cycles/${T}_1`)).status, (await read(`tontines/${T}`)).currentCycle], [65000, 'paid', 2]);
  });
});
