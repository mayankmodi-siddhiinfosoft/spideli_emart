// F23 (APP-SPEC-F23-TONTINE-PENALTY-ADMINS): a tontine's late penalty and its
// several administrators. Batches are built as the app builds them
// (TontineWrites, FinanceLedger.plan); each test breaks one thing. A penalty
// is recorded by the admin (seeded here) and paid once by the member, whole,
// to the cycle's beneficiary; only the creator changes the administrators.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, CAROL, DAVE, MALLORY, plan, batchOf, create, update, patch, without, read, later, day, dbl, inc,
  walletId, platformId, walletFields, walletDoc, poolFields, baseDocs, regionSettings, gateway, union, SERVER_TIME, REGION,
} from '../lib/fixtures.js';
import { Batch, admin, encode } from '../lib/firestore-rest.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const settings = baseDocs()[`finance_settings/${REGION}_tontines`];
const PENALTY = { enabled: true, graceDays: 2, max: { XAF: 2000 } };
const setPenalty = (penalty) => seed(regionSettings(REGION, { tontines: { ...settings, ...(penalty === undefined ? {} : { penalty }) } }));

const T = 't1';
const PEN = `${T}_1_${CAROL}`;
const pen = (id = PEN) => `tontine_penalties/${id}`;

// ---- the app's writes -------------------------------------------------------

/** TontineWrites.create of a group tontine; [terms]: penaltyAmount / penaltyGraceDays, and whatever a test adds. */
function createTontine(uid, tid, terms = {}) {
  return [
    create(`tontines/${tid}`, {
      id: tid, name: 'Club', description: '', rules: '', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 3,
      payoutOrderMethod: 'fixed', startDate: new Date(), status: 'forming', type: 'group', adminIds: [uid], memberIds: [uid], currentCycle: 0,
      potAccountId: `tontine_${tid}`, commissionPercent: dbl(0), ...terms, createdBy: uid, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    create(`tontine_members/${tid}_${uid}`, { id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: SERVER_TIME, createdAt: SERVER_TIME }),
    create(`financial_accounts/tontine_${tid}`, { ...poolFields('tontine_pot', tid, 'XAF'), id: `tontine_${tid}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}

/** TontineWrites.invite, with the tontine's penalty terms. */
const invite = (t, uid, terms = {}) => create(`tontine_members/${t.id}_${uid}`, {
  id: `${t.id}_${uid}`, tontineId: t.id, tontineName: t.name, userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: t.createdBy, invitedByName: t.createdBy,
  contributionAmount: t.contributionAmount, currency: t.currency, frequency: t.frequency, membersLimit: t.membersLimit, startDate: t.startDate, rules: t.rules,
  payoutOrderMethod: t.payoutOrderMethod, commissionPercent: dbl(0), ...terms, invitedAt: SERVER_TIME, createdAt: SERVER_TIME,
});

/** A running tontine: Alice created it (its only administrator), Bob receives cycle 1. [admins]: the administrators. */
function seedTontine({ admins = [ALICE], status = 'active', statuses = {} } = {}) {
  const members = [ALICE, BOB, CAROL];
  const docs = {
    [`tontines/${T}`]: { id: T, name: 'Family', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status, type: 'group', adminIds: admins, memberIds: members, currentCycle: 1, potAccountId: `tontine_${T}`, penaltyAmount: 500, penaltyGraceDays: 2, createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 5000, normalSide: 'credit', status: 'active', lastTxId: '' },
  };
  [BOB, ALICE, CAROL].forEach((uid, i) => {
    docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: admins.includes(uid) ? 'admin' : 'member', status: statuses[uid] || 'active', payoutPosition: i + 1 };
    docs[`tontine_cycles/${T}_${i + 1}`] = { id: `${T}_${i + 1}`, tontineId: T, number: i + 1, beneficiaryUserId: uid, expectedAmount: 15000, collectedAmount: i === 0 ? 5000 : 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) };
  });
  return seed(docs);
}

/** A penalty as the admin's job records it: Carol owes Bob 500 for cycle 1. */
const penaltyDoc = (extra = {}) => ({
  id: PEN, tontineId: T, tontineName: 'Family', cycleId: `${T}_1`, cycleNumber: 1, userId: CAROL, beneficiaryUserId: BOB, regionId: REGION, currency: 'XAF',
  amount: 500, status: 'owed', dueDate: later(-3 * day), createdAt: new Date(), ...extra,
});

/**
 * TontineWrites.payPenalty: the posting member's wallet -> beneficiary's
 * wallet (FinanceLedger.plan, in the spec's own shape: no funding, createdBy
 * 'user:{uid}', the penalty's regionId) and the penalty paid, in one transaction.
 */
function payPenalty(p, { uid = p.userId, amount = p.amount, to = walletId(p.beneficiaryUserId, p.currency), toUser = p.beneficiaryUserId, from = walletId(uid, p.currency), walletExists = true, sourceId = p.id, fee = 0, funding, newAccounts } = {}) {
  const l = plan({
    type: 'tontine_penalty', currency: p.currency, from, to, amount, fee, newAccounts: newAccounts ?? (walletExists ? {} : { [to]: walletFields(toUser, p.currency) }),
    userIds: [uid, toUser], sourceKind: 'tontine_penalties', sourceId, createdBy: uid, ...(funding ? { funding } : {}), description: `Tontine penalty: ${p.tontineName} #${p.cycleNumber}`,
  });
  const writes = patch(l.writes, `ledger_transactions/${l.txId}`, ({ funding: f, ...d }) => ({ ...d, ...(funding ? { funding: f } : {}), regionId: p.regionId, createdBy: `user:${uid}` }));
  return { txId: l.txId, writes: [...writes, update(pen(p.id), { status: 'paid', txId: l.txId, reference: l.reference, paidAt: SERVER_TIME })] };
}

const ledgerOf = (writes) => writes.find((w) => w.path.startsWith('ledger_transactions/')).path;

/** batch.update with adminIds arrayUnion / arrayRemove and the member's role, as the app sends it. */
function adminBatch(who, make, { tid = T, role = make ? 'admin' : 'member', tontine = true, member = true } = {}) {
  const b = new Batch();
  if (tontine) {
    b.update(`tontines/${tid}`, { adminIds: union(who), updatedAt: SERVER_TIME });
    if (!make) {
      const t = b.writes[b.writes.length - 1].updateTransforms.find((x) => x.fieldPath === 'adminIds');
      delete t.appendMissingElements;
      t.removeAllFromArray = { values: [encode(who)] };
    }
  }
  if (member) b.update(`tontine_members/${tid}_${who}`, { role });
  return b;
}

describe('F23: a tontine\'s late penalty', () => {
  beforeEach(async () => {
    await setUp();
    await setPenalty(PENALTY);
  });

  it('created with a penalty within the region\'s max, at the max, with 0, and without one (an older app)', async () => {
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'a1', { penaltyAmount: 500, penaltyGraceDays: 2 }))), '500');
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'a2', { penaltyAmount: 2000, penaltyGraceDays: 2 }))), 'the max itself');
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'a3', { penaltyAmount: 0, penaltyGraceDays: 2 }))), 'none (0)');
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'a4', { penaltyAmount: 0, penaltyGraceDays: 0 }))), 'none, no days');
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'a5'))), 'no field at all');
    const t = await read('tontines/a1');
    assert.deepEqual([t.penaltyAmount, t.penaltyGraceDays], [500, 2]);
  });

  it('refused: above the max, negative, not a whole number, text; the days of grace', async () => {
    const make = async (n, terms) => as(ALICE).commit(batchOf(createTontine(ALICE, n, terms)));
    refused(await make('b1', { penaltyAmount: 2500, penaltyGraceDays: 2 }), 'above the max');
    refused(await make('b2', { penaltyAmount: 2001, penaltyGraceDays: 2 }), 'one above the max');
    refused(await make('b3', { penaltyAmount: -1, penaltyGraceDays: 2 }), 'negative');
    refused(await make('b4', { penaltyAmount: 500.5, penaltyGraceDays: 2 }), 'not whole');
    refused(await make('b5', { penaltyAmount: dbl(500), penaltyGraceDays: 2 }), 'a double');
    refused(await make('b6', { penaltyAmount: '500', penaltyGraceDays: 2 }), 'text');
    refused(await make('b7', { penaltyAmount: null, penaltyGraceDays: 2 }), 'null');
    refused(await make('b8', { penaltyAmount: 500, penaltyGraceDays: 61 }), '61 days');
    refused(await make('b9', { penaltyAmount: 0, penaltyGraceDays: 61 }), '61 days without a penalty');
    refused(await make('b10', { penaltyAmount: 500, penaltyGraceDays: -1 }), 'negative days');
    refused(await make('b11', { penaltyAmount: 500, penaltyGraceDays: dbl(2) }), 'days as a double');
    refused(await make('b12', { penaltyAmount: 500, penaltyGraceDays: 0 }), 'fewer days than the region\'s');
    refused(await make('b13', { penaltyAmount: 500 }), 'the region\'s days left out');
    refused(await make('b14', { penaltyAmount: 500, penaltyGraceDays: 2, resumedAt: SERVER_TIME }), 'resumedAt is the admin\'s');
    refused(await make('b15', { penaltyAmount: 500, penaltyGraceDays: 2, penaltiesClosedAt: SERVER_TIME }), 'penaltiesClosedAt is the admin\'s');
    allowed(await make('b16', { penaltyAmount: 500, penaltyGraceDays: 2 }), 'the same without it');
  });

  it('the region\'s switch: off or absent, only no penalty; no max for the currency = no limit; no days = 0', async () => {
    const make = async (n, terms) => as(ALICE).commit(batchOf(createTontine(ALICE, n, terms)));
    for (const [n, penalty] of [['c1', { ...PENALTY, enabled: false }], ['c2', { graceDays: 2, max: { XAF: 2000 } }], ['c3', undefined], ['c4', null]]) {
      await setPenalty(penalty);
      refused(await make(`${n}x`, { penaltyAmount: 500, penaltyGraceDays: 2 }), `a penalty while not offered (${n})`);
      allowed(await make(`${n}y`, { penaltyAmount: 0, penaltyGraceDays: 0 }), `none (${n})`);
      allowed(await make(`${n}z`), `no field (${n})`);
    }
    await setPenalty({ enabled: true, graceDays: 60, max: { EUR: 100 } });
    allowed(await make('c5', { penaltyAmount: 900000, penaltyGraceDays: 60 }), 'no max for XAF; 60 days');
    await setPenalty({ enabled: true });
    allowed(await make('c6', { penaltyAmount: 900000, penaltyGraceDays: 0 }), 'no max, no days set');
  });

  it('an invitation shows the tontine\'s own penalty terms, and joining keeps them', async () => {
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'd1', { penaltyAmount: 500, penaltyGraceDays: 2 }))));
    const t = await read('tontines/d1');
    refused(await as(ALICE).commit(batchOf([invite(t, BOB)])), 'the penalty hidden');
    refused(await as(ALICE).commit(batchOf([invite(t, BOB, { penaltyAmount: 100, penaltyGraceDays: 2 })])), 'another amount');
    refused(await as(ALICE).commit(batchOf([invite(t, BOB, { penaltyAmount: 500, penaltyGraceDays: 30 })])), 'other days');
    allowed(await as(ALICE).commit(batchOf([invite(t, BOB, { penaltyAmount: 500, penaltyGraceDays: 2 })])));
    const join = [update(`tontine_members/d1_${BOB}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update('tontines/d1', { memberIds: union(BOB), updatedAt: SERVER_TIME })];
    refused(await as(BOB).commit(batchOf(patch(join, 'tontines/d1', (d) => ({ ...d, penaltyAmount: 0 })))), 'joining and dropping the penalty');
    refused(await as(BOB).commit(batchOf(patch(join, `tontine_members/d1_${BOB}`, (d) => ({ ...d, penaltyAmount: 0 })))), 'rewriting the invitation\'s terms');
    refused(await as(BOB).commit(batchOf(patch(join, `tontine_members/d1_${BOB}`, (d) => ({ ...d, role: 'admin' })))), 'joining as an administrator');
    allowed(await as(BOB).commit(batchOf(join)));
    // A declined invitation, invited again: the terms with it.
    allowed(await as(ALICE).commit(batchOf([invite(t, CAROL, { penaltyAmount: 500, penaltyGraceDays: 2 })])));
    allowed(await as(CAROL).commit(batchOf([update(`tontine_members/d1_${CAROL}`, { status: 'declined', respondedAt: SERVER_TIME })])));
    const { createdAt, ...again } = invite(t, CAROL, { penaltyAmount: 500, penaltyGraceDays: 2 }).data;
    refused(await as(ALICE).commit(batchOf([update(`tontine_members/d1_${CAROL}`, { ...again, penaltyAmount: 1 })])), 'again, with another amount');
    allowed(await as(ALICE).commit(batchOf([update(`tontine_members/d1_${CAROL}`, again)])), 'again');
  });

  it('a tontine without a penalty: invitations with 0, or without the fields', async () => {
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'e1'))));
    const t = await read('tontines/e1');
    allowed(await as(ALICE).commit(batchOf([invite(t, BOB)])));
    allowed(await as(ALICE).commit(batchOf([invite(t, CAROL, { penaltyAmount: 0, penaltyGraceDays: 0 })])));
    refused(await as(ALICE).commit(batchOf([invite(t, DAVE, { penaltyAmount: 500, penaltyGraceDays: 0 })])), 'a penalty the tontine does not have');
  });

  it('nobody changes the terms, the creator, or the admin\'s fields afterwards', async () => {
    await seedTontine({ admins: [ALICE, BOB] });
    await seed({ [`tontines/f0`]: { id: 'f0', name: 'New', currency: 'XAF', contributionAmount: 5000, status: 'forming', adminIds: [ALICE], memberIds: [ALICE], membersLimit: 3, penaltyAmount: 500, penaltyGraceDays: 2, createdBy: ALICE } });
    for (const uid of [ALICE, BOB, CAROL]) {
      for (const change of [{ penaltyAmount: 0 }, { penaltyAmount: 1000 }, { penaltyGraceDays: 60 }, { createdBy: uid === ALICE ? BOB : uid }, { resumedAt: SERVER_TIME }, { penaltiesClosedAt: SERVER_TIME }]) {
        refused(await as(uid).commit(batchOf([update(`tontines/${T}`, { ...change, updatedAt: SERVER_TIME })])), `${uid} ${Object.keys(change)}`);
      }
      for (const change of [{ penaltyCheckedAt: SERVER_TIME }, { penaltyOutcome: 'none' }, { penaltyCount: 0 }]) {
        refused(await as(uid).commit(batchOf([update(`tontine_cycles/${T}_1`, { ...change, updatedAt: SERVER_TIME })])), `${uid} ${Object.keys(change)}`);
      }
    }
    refused(await as(ALICE).commit(batchOf([update('tontines/f0', { penaltyAmount: 0, updatedAt: SERVER_TIME })])), 'while it forms');
    // With a write that is allowed: a contribution, or a new administrator.
    const id = `${T}_1_${CAROL}`;
    const p = plan({ type: 'tontine_contribution', from: walletId(CAROL), to: `tontine_${T}`, amount: 5000, userIds: [CAROL], sourceKind: 'tontine_contributions', sourceId: id, createdBy: CAROL });
    const contribution = [
      create(`tontine_contributions/${id}`, { id, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, userId: CAROL, amount: 5000, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, funding: 'wallet', paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
      ...p.writes,
      update(`tontine_cycles/${T}_1`, { collectedAmount: inc(5000), lastTxId: p.txId, updatedAt: SERVER_TIME }),
    ];
    for (const extra of [{ penaltyCheckedAt: SERVER_TIME }, { penaltyOutcome: 'nobody_paid' }, { penaltyCount: 0 }]) {
      refused(await as(CAROL).commit(batchOf(patch(contribution, `tontine_cycles/${T}_1`, (d) => ({ ...d, ...extra })))), `a contribution writing ${Object.keys(extra)}`);
    }
    allowed(await as(CAROL).commit(batchOf(contribution)), 'the same contribution alone (late or not)');
    const b = adminBatch(CAROL, true);
    b.update(`tontines/${T}`, { adminIds: union(CAROL), penaltyAmount: 0, updatedAt: SERVER_TIME });
    refused(await as(ALICE).commit(b), 'a new administrator and another penalty');
  });

  it('starting a tontine: its cycles never carry the job\'s fields', async () => {
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'g1', { penaltyAmount: 500, penaltyGraceDays: 2 }))));
    const t = await read('tontines/g1');
    allowed(await as(ALICE).commit(batchOf([invite(t, BOB, { penaltyAmount: 500, penaltyGraceDays: 2 })])));
    allowed(await as(BOB).commit(batchOf([update(`tontine_members/g1_${BOB}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update('tontines/g1', { memberIds: union(BOB), updatedAt: SERVER_TIME })])));
    const start = [
      update('tontines/g1', { status: 'active', currentCycle: 1, nextDueAt: new Date(), startedAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ...[ALICE, BOB].map((uid, i) => create(`tontine_cycles/g1_${i + 1}`, { id: `g1_${i + 1}`, tontineId: 'g1', number: i + 1, dueDate: new Date(), beneficiaryUserId: uid, expectedAmount: 10000, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', createdAt: SERVER_TIME })),
    ];
    refused(await as(ALICE).commit(batchOf(patch(start, 'tontine_cycles/g1_1', (d) => ({ ...d, penaltyOutcome: 'none' })))), 'a cycle already decided');
    refused(await as(ALICE).commit(batchOf(patch(start, 'tontines/g1', (d) => ({ ...d, penaltyAmount: 0 })))), 'starting without the penalty');
    allowed(await as(ALICE).commit(batchOf(start)));
    assert.equal((await read('tontines/g1')).penaltyAmount, 500);
  });
});

describe('F23: paying a penalty', () => {
  beforeEach(async () => {
    await setUp();
    await setPenalty(PENALTY);
    await seedTontine();
    await seed({ [pen()]: penaltyDoc() });
  });

  it('the member pays it: wallet -500, beneficiary +500, the pot unchanged, paid once', async () => {
    const p = payPenalty(penaltyDoc());
    allowed(await as(CAROL).commit(batchOf(p.writes)));
    assert.equal((await read(`financial_accounts/${walletId(CAROL)}`)).balance, 49500);
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50500);
    assert.equal((await read(`financial_accounts/tontine_${T}`)).balance, 5000);
    assert.equal((await read(`tontine_cycles/${T}_1`)).collectedAmount, 5000);
    const d = await read(pen());
    assert.deepEqual([d.status, d.txId, d.amount], ['paid', p.txId, 500]);
    const tx = await read(`ledger_transactions/${p.txId}`);
    assert.deepEqual([tx.type, tx.userIds, tx.lines.map((l) => l.amount)], ['tontine_penalty', [CAROL, BOB], [500, 500]]);
    assert.deepEqual([tx.createdBy, tx.regionId, 'funding' in tx], [`user:${CAROL}`, REGION, false]);
    assert.deepEqual(Object.keys(tx).sort(), ['accountIds', 'createdAt', 'createdBy', 'currency', 'description', 'id', 'lines', 'reference', 'regionId', 'source', 'status', 'type', 'userIds']);
    allowed(await as(BOB).get(`ledger_transactions/${p.txId}`), 'the beneficiary reads the posting');
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc()).writes)), 'paid already');
  });

  it('the beneficiary\'s wallet is opened by the penalty; after the tontine is finished too', async () => {
    const b = new Batch();
    b.delete(`financial_accounts/${walletId(BOB)}`);
    assert.ok((await admin.commit(b)).ok);
    await seedTontine({ status: 'completed' });
    assert.equal((await as(CAROL).get(`financial_accounts/${walletId(BOB)}`)).status, 404, 'a missing wallet reads as missing, not refused');
    refused(await as(CAROL).commit(batchOf(patch(payPenalty(penaltyDoc(), { walletExists: false }).writes, `financial_accounts/${walletId(BOB)}`, (d) => ({ ...d, balance: 5000 })))), 'opened with more');
    allowed(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc(), { walletExists: false }).writes)));
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 500);
  });

  it('only the member it names pays it', async () => {
    for (const uid of [ALICE, BOB, DAVE]) refused(await as(uid).commit(batchOf(payPenalty(penaltyDoc(), { uid }).writes)), `${uid} pays Carol's penalty`);
    refused(await as(ALICE).commit(batchOf(payPenalty(penaltyDoc()).writes)), 'someone debits Carol\'s wallet');
    refused(await as(null).commit(batchOf(payPenalty(penaltyDoc()).writes)), 'signed out');
  });

  it('the penalty\'s own amount and beneficiary, whole: nothing else', async () => {
    const p = penaltyDoc();
    refused(await as(CAROL).commit(batchOf(payPenalty(p, { amount: 400 }).writes)), 'less');
    refused(await as(CAROL).commit(batchOf(payPenalty(p, { amount: 600 }).writes)), 'more');
    refused(await as(CAROL).commit(batchOf(payPenalty(p, { to: walletId(DAVE), toUser: DAVE }).writes)), 'to someone else');
    refused(await as(CAROL).commit(batchOf(payPenalty(p, { to: platformId(), toUser: CAROL }).writes)), 'to the platform');
    refused(await as(CAROL).commit(batchOf(payPenalty(p, { to: `tontine_${T}`, toUser: CAROL }).writes)), 'into the pot');
    // Three lines: the posting's own rule reaches the expression limit while refusing it; the penalty's rule refuses it too (2 lines only).
    denied(await as(CAROL).commit(batchOf(payPenalty(p, { amount: 500, fee: 25 }).writes)), 'with a commission (a third line)');
    denied(await as(CAROL).commit(batchOf(payPenalty(p, { amount: 475, fee: 25 }).writes)), 'a commission off the penalty');
    const bad = payPenalty(p).writes;
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, lines: [d.lines[0], { ...d.lines[1], amount: 400 }] })))), 'lines that do not balance');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, type: 'transfer' })))), 'another type');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, source: { kind: 'money_transfers', id: PEN } })))), 'another source');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, userIds: [CAROL] })))), 'the beneficiary left out of userIds');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, createdBy: `user:${BOB}` })))), 'createdBy someone else');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, createdBy: 'admin' })))), 'createdBy the admin');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, gateway: { method: 'stripe', reference: 'pi_1' } })))), 'a gateway on it');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, funding: 'main_wallet' })))), 'another funding');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, funding: 'gateway', gateway: { method: 'stripe', reference: 'pi_1' } })))), 'funded by a gateway');
    refused(await as(CAROL).commit(batchOf(patch(bad, ledgerOf(bad), (d) => ({ ...d, extra: 1 })))), 'another key');
    allowed(await as(CAROL).commit(batchOf(patch(payPenalty(p).writes, pen(), (d) => d))), 'as it is');
  });

  it('an older wallet of the payer (its own id) pays too; nobody else\'s, nor one of another currency', async () => {
    const old = 'acc_old_carol';
    await seed({ [`financial_accounts/${old}`]: { ...walletDoc(CAROL, 'XAF', 2000), id: old } });
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc(), { from: walletId(ALICE) }).writes)), 'someone else\'s wallet');
    await seed({ 'financial_accounts/acc_eur': { ...walletDoc(CAROL, 'EUR', 2000), id: 'acc_eur' } });
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc(), { from: 'acc_eur' }).writes)), 'a wallet of another currency');
    allowed(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc(), { from: old }).writes)));
    assert.equal((await read(`financial_accounts/${old}`)).balance, 1500);
    assert.equal((await read(`financial_accounts/${walletId(CAROL)}`)).balance, 50000, 'the other wallet is untouched');
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50500);
  });

  it('every other type keeps the strict shape: funding there, createdBy the uid', async () => {
    const id = `${T}_1_${CAROL}`;
    const contribution = () => {
      const p = plan({ type: 'tontine_contribution', from: walletId(CAROL), to: `tontine_${T}`, amount: 5000, userIds: [CAROL], sourceKind: 'tontine_contributions', sourceId: id, createdBy: CAROL });
      return [
        create(`tontine_contributions/${id}`, { id, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, userId: CAROL, amount: 5000, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
        ...p.writes,
        update(`tontine_cycles/${T}_1`, { collectedAmount: inc(5000), lastTxId: p.txId, updatedAt: SERVER_TIME }),
      ];
    };
    const tx = (fn) => { const w = contribution(); return batchOf(patch(w, ledgerOf(w), fn)); };
    refused(await as(CAROL).commit(tx(({ funding, ...d }) => d)), 'no funding');
    refused(await as(CAROL).commit(tx((d) => ({ ...d, createdBy: `user:${CAROL}` }))), 'createdBy user:uid');
    allowed(await as(CAROL).commit(batchOf(contribution())), 'the contribution as it is');
  });

  it('every account of the posting moves in the same batch, by its line', async () => {
    const w = payPenalty(penaltyDoc()).writes;
    refused(await as(CAROL).commit(batchOf(without(w, pen()))), 'the posting without the penalty');
    refused(await as(CAROL).commit(batchOf(without(w, `financial_accounts/${walletId(CAROL)}`))), 'the member\'s wallet left out');
    refused(await as(CAROL).commit(batchOf(without(w, `financial_accounts/${walletId(BOB)}`))), 'the beneficiary\'s wallet left out');
    refused(await as(CAROL).commit(batchOf(without(w, ledgerOf(w)))), 'no posting');
    refused(await as(CAROL).commit(batchOf(patch(w, `financial_accounts/${walletId(CAROL)}`, (d) => ({ ...d, balance: inc(-100) })))), 'the wallet debited less');
    refused(await as(CAROL).commit(batchOf(patch(w, `financial_accounts/${walletId(BOB)}`, (d) => ({ ...d, balance: inc(5000) })))), 'the beneficiary credited more');
    refused(await as(CAROL).commit(batchOf([update(pen(), { status: 'paid', txId: 'tx_1760000000000_ABCDEFGH', reference: 'SPF-1', paidAt: SERVER_TIME })])), 'paid on paper only');
    await seed({ [`financial_accounts/${walletId(CAROL)}`]: walletDoc(CAROL, 'XAF', 499) });
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc()).writes)), 'not enough money');
    await seed({ [`financial_accounts/${walletId(CAROL)}`]: { ...walletDoc(CAROL, 'XAF', 50000), status: 'frozen' } });
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc()).writes)), 'a frozen wallet');
    await seed({ [`financial_accounts/${walletId(CAROL)}`]: walletDoc(CAROL, 'XAF', 500) });
    allowed(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc()).writes)), 'just enough');
  });

  it('from the member\'s wallet only: never a pocket or a gateway', async () => {
    const pkt = `pkt_${CAROL}_abcdefgh1`;
    await seed({
      [`wallet_pockets/${pkt}`]: { id: pkt, userId: CAROL, regionId: REGION, name: 'Spend', status: 'active', createdAt: new Date() },
      [`financial_accounts/pocket_${pkt}`]: { id: `pocket_${pkt}`, kind: 'pocket', userId: CAROL, currency: 'XAF', balance: 20000, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc(), { from: `pocket_${pkt}` }).writes)), 'a pocket');
    refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc(), { from: platformId(), funding: gateway('stripe', 'pi_pen') }).writes)), 'a gateway straight to the beneficiary');
  });

  it('the record: owed -> paid with txId, reference, paidAt and nothing else; a cancelled one is not paid', async () => {
    const w = payPenalty(penaltyDoc()).writes;
    const withPen = (fn) => batchOf(patch(w, pen(), fn));
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, status: 'waived' }))), 'waived by the member');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, status: 'owed' }))), 'still owed');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, amount: 0 }))), 'the amount');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, beneficiaryUserId: ALICE }))), 'the beneficiary');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, updatedAt: SERVER_TIME }))), 'another field (updatedAt)');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, paidAt: later(-day) }))), 'another time');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, reference: 'SPF-OTHER' }))), 'another reference');
    refused(await as(CAROL).commit(withPen(({ reference, ...d }) => d)), 'no reference');
    refused(await as(CAROL).commit(withPen(({ paidAt, ...d }) => d)), 'no paidAt');
    refused(await as(CAROL).commit(withPen((d) => ({ ...d, txId: 'tx_1760000000000_ABCDEFGH' }))), 'another posting');
    refused(await as(CAROL).commit(batchOf([update(pen(), { status: 'waived', waivedReason: 'x', waivedBy: CAROL, waivedAt: SERVER_TIME })])), 'cancelled by the member');
    refused(await as(BOB).commit(batchOf([update(pen(), { status: 'waived' })])), 'cancelled by the beneficiary');
    refused(await as(ALICE).commit(batchOf([update(pen(), { status: 'waived' })])), 'cancelled by the tontine\'s administrator');
    for (const status of ['waived', 'paid']) {
      await seed({ [pen()]: penaltyDoc({ status }) });
      refused(await as(CAROL).commit(batchOf(payPenalty(penaltyDoc()).writes)), status);
    }
  });

  it('one posting pays one penalty; an old posting pays none', async () => {
    const second = penaltyDoc({ id: `${T}_2_${CAROL}`, cycleId: `${T}_2`, cycleNumber: 2 });
    await seed({ [pen(second.id)]: second });
    const p = payPenalty(penaltyDoc());
    const set = { status: 'paid', txId: p.txId, reference: p.writes[0].data.reference, paidAt: SERVER_TIME };
    refused(await as(CAROL).commit(batchOf([...p.writes, update(pen(second.id), set)])), 'two penalties, one posting');
    allowed(await as(CAROL).commit(batchOf(p.writes)));
    refused(await as(CAROL).commit(batchOf([update(pen(second.id), set)])), 'the old posting again');
    allowed(await as(CAROL).commit(batchOf(payPenalty(second).writes)), 'the second with its own');
  });

  it('never created or deleted by a client', async () => {
    for (const uid of [ALICE, BOB, CAROL]) {
      refused(await as(uid).commit(batchOf([create(pen('new'), penaltyDoc({ id: 'new' }))])), `${uid} creates one`);
      const b = new Batch();
      b.delete(pen());
      refused(await as(uid).commit(b), `${uid} deletes one`);
    }
  });

  it('read by the member, the beneficiary and the tontine\'s administrators only', async () => {
    for (const uid of [CAROL, BOB, ALICE]) allowed(await as(uid).get(pen()), uid);
    refused(await as(DAVE).get(pen()), 'a stranger');
    refused(await as(MALLORY).get(pen()), 'another stranger');
    refused(await as(null).get(pen()), 'signed out');
    assert.equal((await as(CAROL).get(pen('missing'))).status, 404, 'a missing one reads as missing, not refused');
    // Another member of the same tontine (not an administrator).
    await seed({ [pen('p2')]: penaltyDoc({ id: 'p2', userId: ALICE, beneficiaryUserId: BOB }) });
    refused(await as(CAROL).get(pen('p2')), 'a member who owes nothing there');
    const mine = await as(CAROL).query('tontine_penalties', { where: [['userId', '==', CAROL]] });
    allowed(mine);
    assert.equal(mine.docs.length, 1);
    allowed(await as(CAROL).query('tontine_penalties', { where: [['userId', '==', CAROL], ['tontineId', '==', T]] }), 'the member\'s, on the tontine');
    allowed(await as(BOB).query('tontine_penalties', { where: [['beneficiaryUserId', '==', BOB]] }));
    const all = await as(ALICE).query('tontine_penalties', { where: [['tontineId', '==', T]] });
    allowed(all, 'the administrator lists the tontine\'s');
    assert.equal(all.docs.length, 2);
    refused(await as(CAROL).query('tontine_penalties', { where: [['tontineId', '==', T]] }), 'a member lists everybody\'s');
    refused(await as(CAROL).query('tontine_penalties'), 'no filter');
    refused(await as(DAVE).query('tontine_penalties', { where: [['userId', '==', CAROL]] }), 'someone else\'s');
  });
});

describe('F23: several administrators', () => {
  beforeEach(setUp);

  it('the creator makes a member an administrator and takes it back', async () => {
    await seedTontine();
    allowed(await as(ALICE).commit(adminBatch(CAROL, true)));
    assert.deepEqual((await read(`tontines/${T}`)).adminIds, [ALICE, CAROL]);
    assert.equal((await read(`tontine_members/${T}_${CAROL}`)).role, 'admin');
    allowed(await as(ALICE).commit(adminBatch(BOB, true)), 'a third');
    allowed(await as(ALICE).commit(adminBatch(CAROL, false)), 'one in the middle of the list taken back');
    assert.deepEqual((await read(`tontines/${T}`)).adminIds, [ALICE, BOB]);
    assert.equal((await read(`tontine_members/${T}_${CAROL}`)).role, 'member');
  });

  it('while the tontine forms too', async () => {
    await seedTontine({ status: 'forming' });
    allowed(await as(ALICE).commit(adminBatch(CAROL, true)));
    allowed(await as(ALICE).commit(adminBatch(CAROL, false)));
  });

  it('nobody but the creator, whatever their role', async () => {
    await seedTontine({ admins: [ALICE, BOB] });
    refused(await as(BOB).commit(adminBatch(CAROL, true)), 'a designated administrator adds one');
    refused(await as(BOB).commit(adminBatch(BOB, false)), 'a designated administrator resigns');
    refused(await as(BOB).commit(adminBatch(ALICE, false)), 'a designated administrator removes the creator');
    refused(await as(CAROL).commit(adminBatch(CAROL, true)), 'a member, themself');
    refused(await as(CAROL).commit(adminBatch(BOB, false)), 'a member removes one');
    refused(await as(MALLORY).commit(adminBatch(MALLORY, true, { member: false })), 'a stranger');
    allowed(await as(ALICE).commit(adminBatch(BOB, false)), 'the creator');
    assert.deepEqual((await read(`tontines/${T}`)).adminIds, [ALICE]);
  });

  it('the creator always stays an administrator', async () => {
    await seedTontine({ admins: [ALICE, BOB] });
    refused(await as(ALICE).commit(adminBatch(ALICE, false)), 'removing themself');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: [BOB], updatedAt: SERVER_TIME })])), 'with the whole list');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: [], updatedAt: SERVER_TIME })])), 'an empty list');
    refused(await as(ALICE).commit(batchOf([update(`tontine_members/${T}_${ALICE}`, { role: 'member' })])), 'their own role');
  });

  it('an active member only', async () => {
    for (const status of ['invited', 'declined', 'restricted', 'removed']) {
      await seedTontine({ statuses: { [CAROL]: status } });
      refused(await as(ALICE).commit(adminBatch(CAROL, true)), status);
      await seedTontine({ admins: [ALICE, CAROL], statuses: { [CAROL]: status } });
      refused(await as(ALICE).commit(adminBatch(CAROL, false)), `${status}, taken back`);
    }
    await seedTontine();
    refused(await as(ALICE).commit(adminBatch(DAVE, true)), 'no member document');
    refused(await as(ALICE).commit(adminBatch(DAVE, true, { member: false })), 'not a member at all');
    await seed({ [`tontine_members/${T}_${DAVE}`]: { id: `${T}_${DAVE}`, tontineId: T, userId: DAVE, role: 'member', status: 'active' } });
    refused(await as(ALICE).commit(adminBatch(DAVE, true)), 'not in memberIds');
  });

  it('the list and the role together, one member at a time', async () => {
    await seedTontine();
    refused(await as(ALICE).commit(adminBatch(CAROL, true, { member: false })), 'the list alone');
    refused(await as(ALICE).commit(adminBatch(CAROL, true, { tontine: false })), 'the role alone');
    refused(await as(ALICE).commit(adminBatch(CAROL, true, { role: 'member' })), 'the list without the role');
    refused(await as(ALICE).commit(adminBatch(CAROL, true, { role: 'owner' })), 'another role');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: [ALICE, BOB, CAROL], updatedAt: SERVER_TIME }), update(`tontine_members/${T}_${BOB}`, { role: 'admin' }), update(`tontine_members/${T}_${CAROL}`, { role: 'admin' })])), 'two at once');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: [ALICE, CAROL, CAROL], updatedAt: SERVER_TIME }), update(`tontine_members/${T}_${CAROL}`, { role: 'admin' })])), 'twice in the list');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: [ALICE, CAROL], memberIds: [ALICE, BOB, CAROL, DAVE], updatedAt: SERVER_TIME }), update(`tontine_members/${T}_${CAROL}`, { role: 'admin' })])), 'with another field of the tontine');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: union(CAROL), updatedAt: SERVER_TIME }), update(`tontine_members/${T}_${CAROL}`, { role: 'admin', payoutPosition: 1 })])), 'with another field of the member');
    allowed(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: union(CAROL), updatedAt: SERVER_TIME }), update(`tontine_members/${T}_${CAROL}`, { role: 'admin', updatedAt: SERVER_TIME })])), 'the role with updatedAt');
    refused(await as(ALICE).commit(adminBatch(CAROL, false, { member: false })), 'taken back in the list alone');
    refused(await as(ALICE).commit(adminBatch(CAROL, false, { tontine: false })), 'taken back in the role alone');
    allowed(await as(ALICE).commit(adminBatch(CAROL, false)));
  });

  it('a professional tontine\'s company (an administrator, not a member) designates members', async () => {
    await seedTontine();
    await seed({ [`tontines/${T}`]: { ...(await read(`tontines/${T}`)), type: 'professional', sponsorId: ALICE, memberIds: [BOB, CAROL] } });
    allowed(await as(ALICE).commit(adminBatch(BOB, true)));
    refused(await as(BOB).commit(adminBatch(CAROL, true)), 'the designated one does not');
    allowed(await as(ALICE).commit(adminBatch(BOB, false)));
  });

  it('a designated administrator invites and approves the creator\'s payout, never their own', async () => {
    await seedTontine();
    await seed({
      [`tontine_cycles/${T}_1`]: { ...(await read(`tontine_cycles/${T}_1`)), beneficiaryUserId: ALICE, collectedAmount: 15000, status: 'payout_pending' },
      [`tontine_payouts/${T}_1`]: { id: `${T}_1`, tontineId: T, cycleId: `${T}_1`, cycleNumber: 1, beneficiaryUserId: ALICE, amount: 15000, currency: 'XAF', status: 'pending_approval' },
      [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 15000, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    const approve = (uid) => {
      const p = plan({ type: 'tontine_payout', from: `tontine_${T}`, to: walletId(ALICE), amount: 15000, userIds: [ALICE], sourceKind: 'tontine_payouts', sourceId: `${T}_1`, createdBy: uid });
      return batchOf([
        ...p.writes,
        update(`tontine_payouts/${T}_1`, { status: 'paid', amount: 15000, grossAmount: 15000, commission: 0, commissionPercent: 0, txId: p.txId, reference: p.reference, approvedBy: uid, approvedAt: SERVER_TIME, paidAt: SERVER_TIME }),
        update(`tontine_cycles/${T}_1`, { status: 'paid', paidAt: SERVER_TIME, updatedAt: SERVER_TIME }),
        update(`tontine_cycles/${T}_2`, { status: 'collecting', updatedAt: SERVER_TIME }),
        update(`tontines/${T}`, { currentCycle: 2, nextDueAt: later(30 * day), updatedAt: SERVER_TIME }),
      ]);
    };
    refused(await as(ALICE).commit(approve(ALICE)), 'the creator approves their own');
    refused(await as(CAROL).commit(approve(CAROL)), 'not an administrator yet');
    allowed(await as(ALICE).commit(adminBatch(CAROL, true)));
    allowed(await as(CAROL).commit(approve(CAROL)), 'the designated administrator approves it');
    // And invites, while a tontine forms.
    await setPenalty(PENALTY);
    allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, 'h1', { penaltyAmount: 500, penaltyGraceDays: 2 }))));
    const t = await read('tontines/h1');
    const terms = { penaltyAmount: 500, penaltyGraceDays: 2 };
    allowed(await as(ALICE).commit(batchOf([invite(t, BOB, terms)])));
    allowed(await as(BOB).commit(batchOf([update(`tontine_members/h1_${BOB}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update('tontines/h1', { memberIds: union(BOB), updatedAt: SERVER_TIME })])));
    const byBob = { ...invite(t, DAVE, terms), data: { ...invite(t, DAVE, terms).data, invitedBy: BOB, invitedByName: BOB } };
    refused(await as(BOB).commit(batchOf([byBob])), 'before');
    allowed(await as(ALICE).commit(adminBatch(BOB, true, { tid: 'h1' })));
    allowed(await as(BOB).commit(batchOf([byBob])), 'after');
  });
});
