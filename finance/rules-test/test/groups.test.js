// Savings goals and tontines (design 3.6, 3.7): pools, counters tied to
// their posting, membership, one contribution per cycle and member, payouts
// approved by an admin who is not the beneficiary.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, as, ALICE, BOB, CAROL, DAVE, MALLORY, plan, batchOf, create, update, patch, without, read, newKey, newRef,
  walletId, platformId, walletFields, poolFields, gateway, SERVER_TIME, inc, WALLET, seed, union, later, day, dbl, REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

// ---- savings: SavingsWrites -------------------------------------------------

// F8: every new goal carries the region's commissionPercent (5 in the test
// region), written by the app as a double; null leaves it out.
function createGoal(uid, goalId, { invitedIds = [], commissionPercent = dbl(5) } = {}) {
  return [
    create(`savings_goals/${goalId}`, {
      id: goalId, ownerId: uid, memberIds: [uid], invitedIds, name: 'Trip', purpose: 'travel', description: '', currency: 'XAF',
      targetAmount: 100000, savedAmount: 0, schedule: { frequency: 'monthly', amount: 10000 }, status: 'active', accountId: `goal_${goalId}`,
      ...(commissionPercent === null ? {} : { commissionPercent }), createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    create(`financial_accounts/goal_${goalId}`, { ...poolFields('savings_goal', goalId, 'XAF', [uid]), id: `goal_${goalId}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}

function contribute(uid, goalId, amount, { funding = WALLET } = {}) {
  const id = newKey();
  const p = plan({ type: 'savings_contribution', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: `goal_${goalId}`, amount, userIds: [uid], sourceKind: 'savings_contributions', sourceId: id, createdBy: uid, funding });
  return {
    txId: p.txId,
    writes: [
      create(`savings_contributions/${id}`, { id, goalId, userId: uid, amount, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, funding: funding.method === 'wallet' ? 'wallet' : 'gateway', ...(funding.method === 'wallet' ? {} : { gateway: funding }), createdAt: SERVER_TIME }),
      ...p.writes,
      update(`savings_goals/${goalId}`, { savedAmount: inc(amount), lastTxId: p.txId, updatedAt: SERVER_TIME }),
    ],
  };
}

// TontineCommission.split, as SavingsWrites takes Spideli's commission (F8).
const commissionOf = (amount, pct) => Math.max(0, Math.min(Math.round((amount * pct) / 100), amount - 1));

// As SavingsWrites.withdraw (solo goal): one posting goal -> wallet of the
// amount less Spideli's commission at the goal's rate [pct] (5 for a goal of
// createGoal), the commission a third line to the platform; the record keeps
// amount (what leaves the goal) and adds paidAmount and commission.
function soloWithdraw(uid, goalId, amount, { pct = 5, commission } = {}) {
  const id = newKey();
  const com = commission ?? commissionOf(amount, pct);
  const p = plan({ type: 'savings_withdrawal', from: `goal_${goalId}`, to: walletId(uid), amount: amount - com, fee: com, userIds: [uid], sourceKind: 'savings_withdrawals', sourceId: id, createdBy: uid });
  return [
    create(`savings_withdrawals/${id}`, { id, goalId, userId: uid, amount, currency: 'XAF', destination: { method: 'wallet', accountId: walletId(uid) }, createdAt: SERVER_TIME, status: 'completed', paidAmount: amount - com, commission: com, reference: p.reference, txId: p.txId, completedAt: SERVER_TIME }),
    ...p.writes,
    update(`savings_goals/${goalId}`, { savedAmount: inc(-amount), lastTxId: p.txId, updatedAt: SERVER_TIME }),
  ];
}

// As SavingsWrites.cancel (solo goal with a balance): the whole balance
// leaves the goal, Spideli's commission at the goal's rate off it.
function soloCancel(uid, goalId, balance, { pct = 5, commission } = {}) {
  const com = commission ?? commissionOf(balance, pct);
  const p = plan({ type: 'savings_withdrawal', from: `goal_${goalId}`, to: walletId(uid), amount: balance - com, fee: com, userIds: [uid], sourceKind: 'savings_goals', sourceId: goalId, createdBy: uid });
  return [...p.writes, update(`savings_goals/${goalId}`, { status: 'cancelled', savedAmount: inc(-balance), lastTxId: p.txId, cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })];
}

// ---- tontines: TontineWrites -----------------------------------------------

const T = 't1';
function seedActiveTontine({ beneficiary1 = BOB, commissionPercent } = {}) {
  const members = [ALICE, BOB, CAROL];
  const order = [beneficiary1, ...members.filter((m) => m !== beneficiary1)];
  const docs = {
    [`tontines/${T}`]: { id: T, name: 'Family', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active', adminIds: [ALICE, BOB], memberIds: members, currentCycle: 1, potAccountId: `tontine_${T}`, ...(commissionPercent === undefined ? {} : { commissionPercent }), createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' },
  };
  order.forEach((uid, i) => {
    docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: [ALICE, BOB].includes(uid) ? 'admin' : 'member', status: 'active', payoutPosition: i + 1 };
    docs[`tontine_cycles/${T}_${i + 1}`] = { id: `${T}_${i + 1}`, tontineId: T, number: i + 1, beneficiaryUserId: uid, expectedAmount: 15000, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) };
  });
  return seed(docs);
}

async function tontineContribution(uid, cycleId, { funding = WALLET, from, fundingSource } = {}) {
  const cycle = await read(`tontine_cycles/${cycleId}`);
  const id = `${cycleId}_${uid}`;
  const amount = 5000;
  const completes = cycle.collectedAmount + amount >= cycle.expectedAmount;
  const p = plan({ type: 'tontine_contribution', from: from ?? (funding.method === 'wallet' ? walletId(uid) : platformId()), to: `tontine_${T}`, amount, userIds: [uid], sourceKind: 'tontine_contributions', sourceId: id, createdBy: uid, funding });
  return {
    txId: p.txId,
    writes: [
      create(`tontine_contributions/${id}`, { id, tontineId: T, cycleId, cycleNumber: cycle.number, userId: uid, amount, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, funding: funding.method === 'wallet' ? 'wallet' : 'gateway', ...(funding.method === 'wallet' ? {} : { gateway: funding }), ...(fundingSource ? { fundingSource } : {}), paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
      ...p.writes,
      update(`tontine_cycles/${cycleId}`, { collectedAmount: inc(amount), ...(completes ? { status: 'payout_pending' } : {}), lastTxId: p.txId, updatedAt: SERVER_TIME }),
      ...(completes ? [create(`tontine_payouts/${cycleId}`, { id: cycleId, tontineId: T, cycleId, cycleNumber: cycle.number, beneficiaryUserId: cycle.beneficiaryUserId, amount: cycle.expectedAmount, currency: 'XAF', status: 'pending_approval', createdAt: SERVER_TIME })] : []),
    ],
  };
}

// As the app's TontineWrites.approvePayout: Spideli's commission (F21) at the
// tontine's own commissionPercent comes off the pot as a third line.
async function approvePayout(approver, cycleNumber, { commission } = {}) {
  const cycleId = `${T}_${cycleNumber}`;
  const payout = await read(`tontine_payouts/${cycleId}`);
  const next = await read(`tontine_cycles/${T}_${cycleNumber + 1}`);
  const pct = (await read(`tontines/${T}`)).commissionPercent || 0;
  const com = commission ?? Math.min(Math.round((payout.amount * pct) / 100), payout.amount - 1);
  const p = plan({ type: 'tontine_payout', from: `tontine_${T}`, to: walletId(payout.beneficiaryUserId), amount: payout.amount - com, fee: com, userIds: [payout.beneficiaryUserId], sourceKind: 'tontine_payouts', sourceId: cycleId, createdBy: approver });
  return [
    ...p.writes,
    update(`tontine_payouts/${cycleId}`, { status: 'paid', amount: payout.amount - com, grossAmount: payout.amount, commission: com, commissionPercent: pct, txId: p.txId, reference: p.reference, approvedBy: approver, approvedAt: SERVER_TIME, paidAt: SERVER_TIME }),
    update(`tontine_cycles/${cycleId}`, { status: 'paid', paidAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ...(next
      ? [update(`tontine_cycles/${T}_${cycleNumber + 1}`, { status: 'collecting', updatedAt: SERVER_TIME }), update(`tontines/${T}`, { currentCycle: cycleNumber + 1, nextDueAt: next.dueDate, updatedAt: SERVER_TIME })]
      : [update(`tontines/${T}`, { status: 'completed', completedAt: SERVER_TIME, updatedAt: SERVER_TIME })]),
  ];
}

describe('savings goals', () => {
  beforeEach(setUp);

  it('the owner creates a goal with its empty account; never for someone else, never with money in it', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { invitedIds: [BOB] }))));
    denied(await as(MALLORY).commit(batchOf(patch(createGoal(ALICE, 'g2'), 'savings_goals/g2', (d) => d))), 'ownerId is someone else');
    denied(await as(ALICE).commit(batchOf(patch(createGoal(ALICE, 'g3'), 'savings_goals/g3', (d) => ({ ...d, savedAmount: 50000 })))));
    denied(await as(ALICE).commit(batchOf(patch(createGoal(ALICE, 'g4'), 'financial_accounts/goal_g4', (d) => ({ ...d, balance: 50000 })))));
  });

  it('members and invitees read the goal; a stranger does not', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { invitedIds: [BOB] }))));
    allowed(await as(BOB).get('savings_goals/g1'));
    allowed(await as(BOB).query('savings_goals', { where: [['invitedIds', 'array-contains', BOB]] }));
    denied(await as(MALLORY).get('savings_goals/g1'));
    denied(await as(MALLORY).get('financial_accounts/goal_g1'));
  });

  it('the invitee joins; only themself; a member contributes and savedAmount follows the posting exactly', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { invitedIds: [BOB] }))));
    denied(await as(MALLORY).commit(batchOf([update('savings_goals/g1', { invitedIds: [], memberIds: [ALICE, MALLORY], updatedAt: SERVER_TIME })])), 'not invited');
    allowed(await as(BOB).commit(batchOf([update('savings_goals/g1', { invitedIds: [], memberIds: union(BOB), updatedAt: SERVER_TIME })])));
    const c = contribute(BOB, 'g1', 7000);
    allowed(await as(BOB).commit(batchOf(c.writes)));
    assert.equal((await read('savings_goals/g1')).savedAmount, 7000);
    assert.equal((await read('financial_accounts/goal_g1')).balance, 7000);
    // savedAmount moved by another amount than the posting
    const bad = contribute(BOB, 'g1', 1000);
    denied(await as(BOB).commit(batchOf(patch(bad.writes, 'savings_goals/g1', (d) => ({ ...d, savedAmount: inc(5000) })))), 'savedAmount +5000 for a 1000 posting');
    // no savedAmount update at all
    denied(await as(BOB).commit(batchOf(without(bad.writes, 'savings_goals/g1'))), 'posting without the goal counter');
    // savedAmount moved without any posting
    denied(await as(BOB).commit(batchOf([update('savings_goals/g1', { savedAmount: inc(100000), updatedAt: SERVER_TIME })])));
    // a stranger contributing
    denied(await as(MALLORY).commit(batchOf(contribute(MALLORY, 'g1', 1000).writes)));
  });

  it('a gateway-funded contribution (platform -> goal with its receipt)', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1'))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 3000, { funding: gateway('stripe', 'pi_g1') }).writes)));
    assert.equal((await read('savings_goals/g1')).savedAmount, 3000);
  });

  it('the solo owner withdraws to their own wallet; a group goal only requests; nobody else withdraws', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1'))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 20000).writes)));
    allowed(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 5000))));
    assert.equal((await read('savings_goals/g1')).savedAmount, 15000);
    denied(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 50000))), 'more than saved');
    denied(await as(MALLORY).commit(batchOf(soloWithdraw(MALLORY, 'g1', 1000))), 'a stranger');
    // to someone else's wallet
    const w = soloWithdraw(ALICE, 'g1', 1000);
    const tx = w.find((x) => x.path.startsWith('ledger_transactions/'));
    const redirected = w.map((x) => (x.path === `financial_accounts/${walletId(ALICE)}` ? { ...x, path: `financial_accounts/${walletId(MALLORY)}` } : x))
      .map((x) => (x === tx ? { ...x, data: { ...x.data, lines: [x.data.lines[0], { ...x.data.lines[1], accountId: walletId(MALLORY) }, ...x.data.lines.slice(2)], accountIds: [`goal_g1`, walletId(MALLORY), ...x.data.accountIds.slice(2)], userIds: [MALLORY, ALICE] } } : x));
    denied(await as(ALICE).commit(batchOf(redirected)), 'goal money to another wallet');
    // a group goal: the direct withdrawal is refused, the request is allowed
    allowed(await as(BOB).commit(batchOf(createGoal(BOB, 'g2', { invitedIds: [CAROL] }))));
    allowed(await as(CAROL).commit(batchOf([update('savings_goals/g2', { invitedIds: [], memberIds: union(CAROL), updatedAt: SERVER_TIME })])));
    allowed(await as(CAROL).commit(batchOf(contribute(CAROL, 'g2', 4000).writes)));
    denied(await as(BOB).commit(batchOf(soloWithdraw(BOB, 'g2', 1000))));
    const rid = newKey();
    allowed(await as(CAROL).commit(batchOf([create(`savings_withdrawals/${rid}`, { id: rid, goalId: 'g2', userId: CAROL, amount: 1000, currency: 'XAF', destination: { method: 'wallet', accountId: walletId(CAROL) }, createdAt: SERVER_TIME, status: 'requested' })])));
  });

  it('the solo owner cancels: the whole balance back to the wallet, less Spideli\'s commission (F8)', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1'))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 8000).writes)));
    const cancel = soloCancel(ALICE, 'g1', 8000);
    refused(await as(ALICE).commit(batchOf(patch(cancel, 'savings_goals/g1', (d) => ({ ...d, savedAmount: inc(-7000) })))), 'cancelled with money left in the counter');
    refused(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'g1', 8000, { commission: 0 }))), 'the commission left out (two lines)');
    refused(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'g1', 8000, { commission: 300 }))), 'less than the goal\'s rate');
    refused(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'g1', 8000, { commission: 500 }))), 'more than the goal\'s rate');
    allowed(await as(ALICE).commit(batchOf(cancel)));
    assert.equal((await read('savings_goals/g1')).status, 'cancelled');
    // 8000 at 5 %: Spideli 400, the wallet 7600.
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 100000 - 8000 + 7600);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 400);
    assert.equal((await read('financial_accounts/goal_g1')).balance, 0);
  });

  it('F8: a new goal carries the region\'s commission rate', async () => {
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { commissionPercent: null }))), 'a new goal without commissionPercent');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g2', { commissionPercent: dbl(2) }))), 'a lower rate than the region\'s');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g3', { commissionPercent: 0 }))), 'no commission in a region that takes one');
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g4'))));
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g5', { commissionPercent: 5 }))), 'the same rate as an integer');
    assert.equal((await read('savings_goals/g4')).commissionPercent, 5);
  });

  it('F8: a solo withdrawal of 2,000 at 5 %: the member receives 1,900, Spideli 100, the share falls by 2,000', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1'))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 20000).writes)));
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { commission: 0 }))), 'two lines while a commission is due');
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { commission: 50 }))), 'a wrong split (Spideli 50)');
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { commission: 150 }))), 'a wrong split (Spideli 150)');
    const w = soloWithdraw(ALICE, 'g1', 2000);
    const rec = w[0].path;
    refused(await as(ALICE).commit(batchOf(patch(w, rec, (d) => ({ ...d, paidAmount: 2000, commission: 0 })))), 'the record hiding the commission');
    refused(await as(ALICE).commit(batchOf(patch(w, rec, (d) => ({ ...d, commission: 0 })))), 'the record without the commission amount');
    refused(await as(ALICE).commit(batchOf(patch(w, rec, (d) => ({ ...d, amount: 1900 })))), 'the record\'s amount the paid amount');
    allowed(await as(ALICE).commit(batchOf(w)));
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 100000 - 20000 + 1900);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 100);
    assert.equal((await read('savings_goals/g1')).savedAmount, 18000);
    assert.equal((await read('financial_accounts/goal_g1')).balance, 18000);
    const r = await read(rec);
    assert.deepEqual([r.amount, r.paidAmount, r.commission], [2000, 1900, 100]);
    const tx = await read(`ledger_transactions/${r.txId}`);
    assert.deepEqual(tx.lines.map((l) => l.amount), [2000, 1900, 100]);
  });

  it('F8: a goal created before the commission pays out the whole amount (two lines)', async () => {
    await seed({
      'savings_goals/old': { id: 'old', ownerId: ALICE, memberIds: [ALICE], invitedIds: [], name: 'Old', purpose: 'travel', currency: 'XAF', targetAmount: 100000, savedAmount: 0, status: 'active', accountId: 'goal_old' },
      'financial_accounts/goal_old': { id: 'goal_old', kind: 'savings_goal', refId: 'old', memberIds: [ALICE], currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'old', 10000).writes)));
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'old', 2000, { pct: 5 }))), 'a commission the goal never agreed to');
    const w = soloWithdraw(ALICE, 'old', 2000, { pct: 0 });
    allowed(await as(ALICE).commit(batchOf(w)));
    const r = await read(w[0].path);
    assert.deepEqual([r.amount, r.paidAmount, r.commission], [2000, 2000, 0]);
    refused(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'old', 8000, { pct: 5 }))), 'a commission on cancelling a goal without one');
    allowed(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'old', 8000, { pct: 0 }))));
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 100000);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 0);
  });
});

describe('tontines', () => {
  beforeEach(setUp);

  it('create, invite, accept, start: the app\'s batches', async () => {
    const tid = 'tn';
    const now = new Date();
    allowed(await as(ALICE).commit(batchOf([
      create(`tontines/${tid}`, { id: tid, name: 'Club', description: '', rules: 'Be on time', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 3, payoutOrderMethod: 'fixed', startDate: now, status: 'forming', adminIds: [ALICE], memberIds: [ALICE], currentCycle: 0, potAccountId: `tontine_${tid}`, createdBy: ALICE, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create(`tontine_members/${tid}_${ALICE}`, { id: `${tid}_${ALICE}`, tontineId: tid, tontineName: 'Club', userId: ALICE, displayName: 'A', email: 'a@x.test', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: SERVER_TIME, createdAt: SERVER_TIME }),
      create(`financial_accounts/tontine_${tid}`, { ...poolFields('tontine_pot', tid, 'XAF'), id: `tontine_${tid}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ])));
    const t = await read(`tontines/${tid}`);
    const invite = (uid, by = ALICE) => create(`tontine_members/${tid}_${uid}`, { id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: by, invitedByName: by, contributionAmount: 5000, currency: 'XAF', frequency: 'monthly', membersLimit: 3, startDate: t.startDate, rules: 'Be on time', payoutOrderMethod: 'fixed', invitedAt: SERVER_TIME, createdAt: SERVER_TIME });
    denied(await as(BOB).commit(batchOf([invite(CAROL, BOB)])), 'not an admin');
    denied(await as(ALICE).commit(batchOf(patch([invite(BOB)], `tontine_members/${tid}_${BOB}`, (d) => ({ ...d, contributionAmount: 1000 })))), 'terms differ from the tontine');
    allowed(await as(ALICE).commit(batchOf([invite(BOB)])));
    allowed(await as(ALICE).commit(batchOf([invite(CAROL)])));
    // the invitee reads its own invitation, not the tontine
    allowed(await as(BOB).get(`tontine_members/${tid}_${BOB}`));
    allowed(await as(BOB).query('tontine_members', { where: [['userId', '==', BOB], ['status', '==', 'invited']] }));
    denied(await as(BOB).get(`tontines/${tid}`));
    // someone else cannot accept Bob's invitation
    denied(await as(MALLORY).commit(batchOf([update(`tontine_members/${tid}_${BOB}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update(`tontines/${tid}`, { memberIds: union(MALLORY), updatedAt: SERVER_TIME })])));
    const accept = (uid) => [update(`tontine_members/${tid}_${uid}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update(`tontines/${tid}`, { memberIds: union(uid), updatedAt: SERVER_TIME })];
    allowed(await as(BOB).commit(batchOf(accept(BOB))));
    denied(await as(CAROL).commit(batchOf([accept(CAROL)[1]])), 'joining without an accepted invitation in the batch');
    allowed(await as(CAROL).commit(batchOf(accept(CAROL))));
    allowed(await as(ALICE).commit(batchOf([update(`tontine_members/${tid}_${BOB}`, { payoutPosition: 2 }), update(`tontine_members/${tid}_${CAROL}`, { payoutPosition: 3 })])));
    const start = [
      update(`tontines/${tid}`, { status: 'active', currentCycle: 1, nextDueAt: now, startedAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ...[ALICE, BOB, CAROL].map((uid, i) => create(`tontine_cycles/${tid}_${i + 1}`, { id: `${tid}_${i + 1}`, tontineId: tid, number: i + 1, dueDate: now, beneficiaryUserId: uid, expectedAmount: 15000, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', createdAt: SERVER_TIME })),
    ];
    denied(await as(BOB).commit(batchOf(start)), 'not an admin');
    denied(await as(ALICE).commit(batchOf(patch(start, `tontine_cycles/${tid}_1`, (d) => ({ ...d, expectedAmount: 99999 })))), 'a cycle with another pot');
    allowed(await as(ALICE).commit(batchOf(start)));
    denied(await as(ALICE).commit(batchOf([invite(DAVE)])), 'no invitation once started');
  });

  it('F12: only a verified company creates a professional tontine, as its sponsor; the type and sponsor never change', async () => {
    const now = new Date();
    // As TontineWrites.create: the HR administrator is an admin, not a member, of a professional tontine.
    const tontine = (uid, tid, { type = 'professional', sponsorId = uid, memberIds = type === 'professional' ? [] : [uid] } = {}) => [
      create(`tontines/${tid}`, { id: tid, name: 'Staff', description: '', rules: '', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 3, payoutOrderMethod: 'fixed', startDate: now, status: 'forming', type, ...(sponsorId ? { sponsorId } : {}), adminIds: [uid], memberIds, currentCycle: 0, potAccountId: `tontine_${tid}`, createdBy: uid, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create(`tontine_members/${tid}_${uid}`, { id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Staff', userId: uid, displayName: uid, email: '', role: 'admin', status: 'active', ...(type === 'professional' ? {} : { payoutPosition: 1 }), ...(sponsorId ? { sponsoredBy: sponsorId } : {}), joinedAt: SERVER_TIME, createdAt: SERVER_TIME }),
      create(`financial_accounts/tontine_${tid}`, { ...poolFields('tontine_pot', tid, 'XAF'), id: `tontine_${tid}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ];
    const account = async (uid, extra) => seed({ [`users/${uid}`]: { ...(await read(`users/${uid}`)), ...extra } });
    const refusedNoLimit = (r, what) => { denied(r, what); assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, what); };
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p1'))), 'a personal account');
    await account(ALICE, { accountType: 'business', businessProfile: { status: 'pending', kind: 'company' } });
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p2'))), 'a business account not approved yet');
    await account(ALICE, { accountType: 'business', businessProfile: { status: 'rejected', kind: 'company' } });
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p3'))), 'a rejected business account');
    await account(ALICE, { accountType: 'business', businessProfile: { status: 'approved', kind: 'association' } });
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p4'))), 'an association');
    await account(ALICE, { accountType: 'personal', businessProfile: { status: 'approved', kind: 'company' } });
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p5'))), 'an approved profile on a personal account');
    await account(ALICE, { accountType: 'business', businessProfile: { status: 'approved' } });
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p6', { sponsorId: BOB }))), 'another sponsor than its creator');
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p7', { memberIds: [ALICE] }))), 'the HR administrator as a member');
    allowed(await as(ALICE).commit(batchOf(tontine(ALICE, 'p8'))), 'a verified company (kind absent = company)');
    const t = await read('tontines/p8');
    assert.deepEqual([t.type, t.sponsorId, t.memberIds], ['professional', ALICE, []]);
    // The company (an admin, not a member) runs it: reads its members, invites, starts, reads cycles and pot.
    allowed(await as(ALICE).query('tontine_members', { where: [['tontineId', '==', 'p8']] }), 'the HR administrator lists the members');
    const invite = (uid) => create(`tontine_members/p8_${uid}`, { id: `p8_${uid}`, tontineId: 'p8', tontineName: 'Staff', userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: ALICE, invitedByName: ALICE, sponsoredBy: ALICE, contributionAmount: 5000, currency: 'XAF', frequency: 'monthly', membersLimit: 3, startDate: t.startDate, rules: '', payoutOrderMethod: 'fixed', invitedAt: SERVER_TIME, createdAt: SERVER_TIME });
    refusedNoLimit(await as(ALICE).commit(batchOf([{ ...invite(BOB), data: { ...invite(BOB).data, sponsoredBy: CAROL } }])), 'an invitation naming another sponsor');
    allowed(await as(ALICE).commit(batchOf([invite(BOB)])));
    allowed(await as(ALICE).commit(batchOf([invite(CAROL)])));
    for (const uid of [BOB, CAROL]) {
      allowed(await as(uid).commit(batchOf([update(`tontine_members/p8_${uid}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update('tontines/p8', { memberIds: union(uid), updatedAt: SERVER_TIME })])));
    }
    allowed(await as(ALICE).commit(batchOf([update(`tontine_members/p8_${BOB}`, { payoutPosition: 1 }), update(`tontine_members/p8_${CAROL}`, { payoutPosition: 2 })])));
    allowed(await as(ALICE).commit(batchOf([
      update('tontines/p8', { status: 'active', currentCycle: 1, nextDueAt: now, startedAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ...[BOB, CAROL].map((uid, i) => create(`tontine_cycles/p8_${i + 1}`, { id: `p8_${i + 1}`, tontineId: 'p8', number: i + 1, dueDate: now, beneficiaryUserId: uid, expectedAmount: 10000, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', createdAt: SERVER_TIME })),
    ])), 'the company starts it');
    allowed(await as(ALICE).query('tontine_cycles', { where: [['tontineId', '==', 'p8']] }), 'the HR administrator reads the cycles');
    allowed(await as(ALICE).query('tontine_payouts', { where: [['tontineId', '==', 'p8']] }), 'and the payouts');
    allowed(await as(ALICE).get('financial_accounts/tontine_p8'), 'and the pot');
    denied(await as(MALLORY).query('tontine_members', { where: [['tontineId', '==', 'p8']] }), 'a stranger does not');
    // A group tontine is anyone's, without a sponsor.
    allowed(await as(BOB).commit(batchOf(tontine(BOB, 'g1', { type: 'group', sponsorId: null }))));
    refusedNoLimit(await as(BOB).commit(batchOf(tontine(BOB, 'g2', { type: 'group' }))), 'a group tontine with a sponsor');
    // Never turned into another type, nor given another sponsor.
    refusedNoLimit(await as(BOB).commit(batchOf([update('tontines/g1', { type: 'professional', sponsorId: BOB, updatedAt: SERVER_TIME })])), 'a group tontine made professional');
    refusedNoLimit(await as(ALICE).commit(batchOf([update('tontines/p8', { sponsorId: BOB, updatedAt: SERVER_TIME })])), 'another sponsor');
    // A company that loses its verification keeps its tontine; it cannot create another.
    await account(ALICE, { accountType: 'business', businessProfile: { status: 'rejected' } });
    allowed(await as(ALICE).get('tontines/p8'));
    refusedNoLimit(await as(ALICE).commit(batchOf(tontine(ALICE, 'p9'))), 'no longer verified');
  });

  it('active members read the tontine and its records; a stranger does not', async () => {
    await seedActiveTontine();
    allowed(await as(CAROL).get(`tontines/${T}`));
    allowed(await as(CAROL).query('tontine_cycles', { where: [['tontineId', '==', T]], orderBy: [['number', 'asc']] }));
    allowed(await as(CAROL).query('tontine_members', { where: [['tontineId', '==', T]] }));
    denied(await as(MALLORY).get(`tontines/${T}`));
    denied(await as(MALLORY).query('tontine_cycles', { where: [['tontineId', '==', T]] }));
    denied(await as(MALLORY).get(`financial_accounts/tontine_${T}`));
  });

  it('F17: contributions from pockets, the one that completes the pot included', async () => {
    await seedActiveTontine();
    const pkt = (uid) => `pkt_${uid}_abcdefgh1`;
    const pocket = (uid, balance = 20000) => ({
      [`wallet_pockets/${pkt(uid)}`]: { id: pkt(uid), userId: uid, regionId: REGION, name: 'Spend', purpose: null, status: 'active', createdAt: new Date(), updatedAt: new Date() },
      [`financial_accounts/pocket_${pkt(uid)}`]: { id: `pocket_${pkt(uid)}`, kind: 'pocket', userId: uid, currency: 'XAF', balance, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    const src = (uid) => ({ type: 'pocket', pocketId: pkt(uid), pocketName: 'Spend', accountId: `pocket_${pkt(uid)}` });
    await seed({ ...pocket(ALICE), ...pocket(CAROL) });
    denied(await as(ALICE).commit(batchOf((await tontineContribution(ALICE, `${T}_1`, { from: `pocket_${pkt(ALICE)}` })).writes)), 'from a pocket without its fundingSource');
    allowed(await as(ALICE).commit(batchOf((await tontineContribution(ALICE, `${T}_1`, { from: `pocket_${pkt(ALICE)}`, fundingSource: src(ALICE) })).writes)));
    allowed(await as(BOB).commit(batchOf((await tontineContribution(BOB, `${T}_1`)).writes)), 'from the wallet');
    allowed(await as(CAROL).commit(batchOf((await tontineContribution(CAROL, `${T}_1`, { from: `pocket_${pkt(CAROL)}`, fundingSource: src(CAROL) })).writes)), 'the contribution that completes the pot');
    assert.equal((await read(`tontine_cycles/${T}_1`)).status, 'payout_pending');
    assert.equal((await read(`financial_accounts/pocket_${pkt(CAROL)}`)).balance, 15000);
    assert.equal((await read(`financial_accounts/tontine_${T}`)).balance, 15000);
  });

  it('a member contributes once per cycle; collectedAmount follows the posting; a stranger cannot', async () => {
    await seedActiveTontine();
    const c = await tontineContribution(ALICE, `${T}_1`);
    allowed(await as(ALICE).commit(batchOf(c.writes)));
    assert.equal((await read(`tontine_cycles/${T}_1`)).collectedAmount, 5000);
    // the same member, same cycle, again (create-only id)
    const again = await tontineContribution(ALICE, `${T}_1`);
    denied(await as(ALICE).commit(batchOf(again.writes)), 'second contribution to the same cycle');
    // collectedAmount moved by another amount
    const bob = await tontineContribution(BOB, `${T}_1`);
    denied(await as(BOB).commit(batchOf(patch(bob.writes, `tontine_cycles/${T}_1`, (d) => ({ ...d, collectedAmount: inc(10000) })))));
    denied(await as(BOB).commit(batchOf(without(bob.writes, `tontine_cycles/${T}_1`))), 'without the cycle counter');
    // a non-member
    await seed({ [`financial_accounts/${walletId(MALLORY)}`]: { id: walletId(MALLORY), kind: 'wallet', userId: MALLORY, currency: 'XAF', balance: 50000, normalSide: 'credit', status: 'active', lastTxId: '' } });
    denied(await as(MALLORY).commit(batchOf((await tontineContribution(MALLORY, `${T}_1`)).writes)));
    // another amount than the tontine's
    const odd = await tontineContribution(BOB, `${T}_1`);
    denied(await as(BOB).commit(batchOf(patch(odd.writes, `tontine_contributions/${T}_1_${BOB}`, (d) => ({ ...d, amount: 4000 })))));
    // a cycle that is not collecting
    denied(await as(BOB).commit(batchOf((await tontineContribution(BOB, `${T}_2`)).writes)), 'upcoming cycle');
    allowed(await as(BOB).commit(batchOf(bob.writes)));
  });

  it('the contribution that completes the pot (paid by a gateway: the heaviest batch) opens the payout', async () => {
    await seedActiveTontine();
    allowed(await as(ALICE).commit(batchOf((await tontineContribution(ALICE, `${T}_1`)).writes)));
    allowed(await as(BOB).commit(batchOf((await tontineContribution(BOB, `${T}_1`)).writes)));
    const last = await tontineContribution(CAROL, `${T}_1`, { funding: gateway('flutterwave', 'FLW-T1') });
    denied(await as(CAROL).commit(batchOf(without(last.writes, `tontine_payouts/${T}_1`).map((w) => (w.path === `tontine_cycles/${T}_1` ? { ...w, data: { collectedAmount: w.data.collectedAmount, lastTxId: w.data.lastTxId, updatedAt: SERVER_TIME } } : w)))), 'completing without moving to payout_pending');
    allowed(await as(CAROL).commit(batchOf(last.writes)));
    assert.equal((await read(`tontine_cycles/${T}_1`)).status, 'payout_pending');
    assert.equal((await read(`tontine_payouts/${T}_1`)).status, 'pending_approval');
    assert.equal((await read(`financial_accounts/tontine_${T}`)).balance, 15000);
  });

  it('a payout is approved by an admin who is not the beneficiary, once, to the beneficiary', async () => {
    await seedActiveTontine({ beneficiary1: BOB });
    for (const u of [ALICE, BOB, CAROL]) allowed(await as(u).commit(batchOf((await tontineContribution(u, `${T}_1`)).writes)));
    denied(await as(BOB).commit(batchOf(await approvePayout(BOB, 1))), 'the beneficiary (an admin) approves their own payout');
    denied(await as(CAROL).commit(batchOf(await approvePayout(CAROL, 1))), 'not an admin');
    // an admin redirecting the pot to themself
    const redirect = (await approvePayout(ALICE, 1)).map((w) => {
      if (w.path === `financial_accounts/${walletId(BOB)}`) return { ...w, path: `financial_accounts/${walletId(ALICE)}` };
      if (w.path.startsWith('ledger_transactions/')) return { ...w, data: { ...w.data, lines: [w.data.lines[0], { ...w.data.lines[1], accountId: walletId(ALICE) }], accountIds: [`tontine_${T}`, walletId(ALICE)], userIds: [ALICE] } };
      return w;
    });
    denied(await as(ALICE).commit(batchOf(redirect)), 'pot paid to the approver');
    allowed(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1))));
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000 - 5000 + 15000);
    assert.equal((await read(`tontines/${T}`)).currentCycle, 2);
    assert.equal((await read(`tontine_cycles/${T}_2`)).status, 'collecting');
    // paid already: never twice
    denied(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1))));
  });

  it('the payout takes the tontine\'s commission for Spideli, exactly, in the same posting (F21)', async () => {
    await seedActiveTontine({ beneficiary1: BOB, commissionPercent: 5 });
    for (const u of [ALICE, BOB, CAROL]) allowed(await as(u).commit(batchOf((await tontineContribution(u, `${T}_1`)).writes)));
    denied(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1, { commission: 0 }))), 'the commission left out');
    denied(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1, { commission: 100 }))), 'less than the tontine\'s rate');
    denied(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1, { commission: 1500 }))), 'more than the tontine\'s rate');
    allowed(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1))));
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000 - 5000 + 14250);
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 750);
    assert.equal((await read(`financial_accounts/tontine_${T}`)).balance, 0);
    const po = await read(`tontine_payouts/${T}_1`);
    assert.deepEqual([po.amount, po.grossAmount, po.commission, po.commissionPercent], [14250, 15000, 750, 5]);
  });

  it('a tontine created before the commission pays the whole pot (F21)', async () => {
    await seedActiveTontine({ beneficiary1: BOB });
    for (const u of [ALICE, BOB, CAROL]) allowed(await as(u).commit(batchOf((await tontineContribution(u, `${T}_1`)).writes)));
    denied(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1, { commission: 750 }))), 'a commission the tontine never agreed to');
    allowed(await as(ALICE).commit(batchOf(await approvePayout(ALICE, 1))));
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000 - 5000 + 15000);
  });

  it('only active members raise disputes', async () => {
    await seedActiveTontine();
    const d = (uid) => create(`tontine_disputes/${newKey()}`, { tontineId: T, raisedBy: uid, subject: 'Late', description: 'Cycle 1 is late', status: 'open', createdAt: SERVER_TIME });
    allowed(await as(CAROL).commit(batchOf([d(CAROL)])));
    denied(await as(MALLORY).commit(batchOf([d(MALLORY)])));
  });
});
