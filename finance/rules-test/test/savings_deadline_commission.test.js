// F84 (APP-SPEC-F84-SAVINGS-DEADLINE-COMMISSION): a savings goal created with a
// deadline carries the region's commission before the deadline and on or after
// it; the solo owner's withdrawals and cancellation take the rate of the day;
// the deadline of such a goal is fixed. The spec's example: single 1 %,
// before 5 %, on or after 0.5 %.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, as, ALICE, BOB, MALLORY, plan, batchOf, create, update, patch, read, newKey, walletId, platformId, poolFields,
  SERVER_TIME, inc, WALLET, seed, union, later, day, dbl, REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const SETTINGS = `finance_settings/${REGION}_savings`;

/** The region's savings settings with F84's rates ([before]/[after] null: left blank). */
async function rates({ flat = 1, before = 5, after = 0.5 } = {}) {
  const cfg = { ...(await read(SETTINGS)), commissionPercent: flat };
  delete cfg.commissionBeforeDeadlinePercent;
  delete cfg.commissionAfterDeadlinePercent;
  if (before !== null) cfg.commissionBeforeDeadlinePercent = before;
  if (after !== null) cfg.commissionAfterDeadlinePercent = after;
  await seed({ [SETTINGS]: cfg });
}

// As SavingsWrites.create: [deadline] a Date or null; [extra] the F84 fields.
function createGoal(uid, goalId, { deadline = later(30 * day), flat = dbl(1), extra = {}, invitedIds = [] } = {}) {
  return [
    create(`savings_goals/${goalId}`, {
      id: goalId, ownerId: uid, memberIds: [uid], invitedIds, name: 'Trip', purpose: 'travel', description: '', currency: 'XAF',
      targetAmount: 100000, savedAmount: 0, status: 'active', accountId: `goal_${goalId}`, commissionPercent: flat,
      ...(deadline ? { deadline } : {}), ...extra, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    create(`financial_accounts/goal_${goalId}`, { ...poolFields('savings_goal', goalId, 'XAF', [uid]), id: `goal_${goalId}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}
const F84 = { commissionBeforeDeadlinePercent: dbl(5), commissionAfterDeadlinePercent: dbl(0.5) };

function contribute(uid, goalId, amount) {
  const id = newKey();
  const p = plan({ type: 'savings_contribution', from: walletId(uid), to: `goal_${goalId}`, amount, userIds: [uid], sourceKind: 'savings_contributions', sourceId: id, createdBy: uid, funding: WALLET });
  return [
    create(`savings_contributions/${id}`, { id, goalId, userId: uid, amount, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, funding: 'wallet', createdAt: SERVER_TIME }),
    ...p.writes,
    update(`savings_goals/${goalId}`, { savedAmount: inc(amount), lastTxId: p.txId, updatedAt: SERVER_TIME }),
  ];
}

const commissionOf = (amount, pct) => Math.max(0, Math.min(Math.round((amount * pct) / 100), amount - 1));

// As SavingsWrites.withdraw (solo goal) at [pct]; [record] the F84 fields of the record (null: none).
function soloWithdraw(uid, goalId, amount, { pct, record = null, commission } = {}) {
  const id = newKey();
  const com = commission ?? commissionOf(amount, pct);
  const p = plan({ type: 'savings_withdrawal', from: `goal_${goalId}`, to: walletId(uid), amount: amount - com, fee: com, userIds: [uid], sourceKind: 'savings_withdrawals', sourceId: id, createdBy: uid });
  return [
    create(`savings_withdrawals/${id}`, {
      id, goalId, userId: uid, amount, currency: 'XAF', destination: { method: 'wallet', accountId: walletId(uid) }, createdAt: SERVER_TIME, status: 'completed',
      paidAmount: amount - com, commission: com, ...(record ?? {}), reference: p.reference, txId: p.txId, completedAt: SERVER_TIME,
    }),
    ...p.writes,
    update(`savings_goals/${goalId}`, { savedAmount: inc(-amount), lastTxId: p.txId, updatedAt: SERVER_TIME }),
  ];
}

function soloCancel(uid, goalId, balance, { pct }) {
  const com = commissionOf(balance, pct);
  const p = plan({ type: 'savings_withdrawal', from: `goal_${goalId}`, to: walletId(uid), amount: balance - com, fee: com, userIds: [uid], sourceKind: 'savings_goals', sourceId: goalId, createdBy: uid });
  return [...p.writes, update(`savings_goals/${goalId}`, { status: 'cancelled', savedAmount: inc(-balance), lastTxId: p.txId, cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })];
}

/** A goal whose deadline has passed (seeded: the app never picks a past day), with [balance] saved. */
async function pastGoal(goalId, balance, extra = F84) {
  await seed({
    [`savings_goals/${goalId}`]: {
      id: goalId, ownerId: ALICE, memberIds: [ALICE], invitedIds: [], name: 'Past', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 100000,
      savedAmount: balance, status: 'active', accountId: `goal_${goalId}`, commissionPercent: 1, deadline: later(-2 * day),
      ...Object.fromEntries(Object.entries(extra).map(([k, v]) => [k, v && v.__double !== undefined ? v.__double : v])),
    },
    [`financial_accounts/goal_${goalId}`]: { id: `goal_${goalId}`, kind: 'savings_goal', refId: goalId, memberIds: [ALICE], currency: 'XAF', balance, normalSide: 'credit', status: 'active', lastTxId: '' },
  });
}

describe('F84: savings goals, a commission before and after the deadline', () => {
  beforeEach(async () => {
    await setUp();
    await rates();
  });

  it('a goal with a deadline carries the region\'s two rates, exactly; a goal without one carries neither', async () => {
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1'))), 'a deadline without the rates');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g2', { extra: { commissionBeforeDeadlinePercent: dbl(5) } }))), 'the "on or after" rate left out');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g3', { extra: { ...F84, commissionBeforeDeadlinePercent: dbl(1) } }))), 'a lower "before" rate');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g4', { extra: { ...F84, commissionAfterDeadlinePercent: 0 } }))), 'no commission after the deadline');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g5', { deadline: null, extra: F84 }))), 'the rates on a goal without a deadline');
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g6', { deadline: '2027-04-11', extra: F84 }))), 'the rates with a deadline as text');
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g7', { extra: F84 }))));
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g8', { deadline: null }))), 'no deadline: the single rate only (F8)');
    const g = await read('savings_goals/g7');
    assert.deepEqual([g.commissionPercent, g.commissionBeforeDeadlinePercent, g.commissionAfterDeadlinePercent], [1, 5, 0.5]);
  });

  it('a blank rate in the settings is left out of the goal; a region without the rates: goals as before F84', async () => {
    await rates({ after: null });
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { extra: F84 }))), 'a rate the region left blank');
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g2', { extra: { commissionBeforeDeadlinePercent: dbl(5) } }))));
    await rates({ before: null, after: null });
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g3', { extra: { commissionBeforeDeadlinePercent: dbl(5) } }))), 'a rate the region does not have');
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g4'))), 'a deadline, no F84 rate: as before');
    await rates({ before: 0, after: null });
    refused(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g5'))), 'a 0 % rate is a rate: it is copied');
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g6', { extra: { commissionBeforeDeadlinePercent: 0 } }))));
  });

  it('before the deadline a solo withdrawal of 2,000 takes 5 %: 1,900 to the wallet, 100 to Spideli', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { extra: F84 }))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 20000))));
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { pct: 1 }))), 'the single rate before the deadline');
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { pct: 0.5 }))), 'the "on or after" rate before the deadline');
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { pct: 5, record: { commissionPercent: dbl(0.5), commissionRule: 'after_deadline' } }))), 'the record naming another rate');
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { pct: 5, record: { commissionPercent: 5, commissionRule: 'early' } }))), 'an unknown rule');
    const w = soloWithdraw(ALICE, 'g1', 2000, { pct: 5, record: { commissionPercent: 5, commissionRule: 'before_deadline' } });
    allowed(await as(ALICE).commit(batchOf(w)));
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 100);
    const r = await read(w[0].path);
    assert.deepEqual([r.amount, r.paidAmount, r.commission, r.commissionPercent, r.commissionRule], [2000, 1900, 100, 5, 'before_deadline']);
  });

  it('on or after the deadline a withdrawal of 2,000 takes 0.5 %: 1,990; a blank "after" rate: the single rate', async () => {
    await pastGoal('p1', 20000);
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'p1', 2000, { pct: 5 }))), 'the "before" rate after the deadline');
    allowed(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'p1', 2000, { pct: 0.5, record: { commissionPercent: 0.5, commissionRule: 'after_deadline' } }))));
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 10);
    await pastGoal('p2', 20000, { commissionBeforeDeadlinePercent: 5 });
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'p2', 2000, { pct: 0.5 }))), 'no "after" rate on the goal');
    allowed(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'p2', 2000, { pct: 1, record: { commissionPercent: 1, commissionRule: 'flat' } }))));
  });

  it('the solo owner cancels before the deadline: the whole balance less 5 %', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { extra: F84 }))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 8000))));
    refused(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'g1', 8000, { pct: 1 }))), 'the single rate');
    allowed(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'g1', 8000, { pct: 5 }))));
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 400);
    await pastGoal('p1', 8000);
    allowed(await as(ALICE).commit(batchOf(soloCancel(ALICE, 'p1', 8000, { pct: 0.5 }))));
  });

  it('the deadline of a goal with the rates is fixed; the rates never change; other edits as before', async () => {
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1', { extra: F84 }))));
    refused(await as(ALICE).commit(batchOf([update('savings_goals/g1', { deadline: later(-1 * day), updatedAt: SERVER_TIME })])), 'the deadline moved earlier');
    refused(await as(ALICE).commit(batchOf([update('savings_goals/g1', { deadline: later(60 * day), updatedAt: SERVER_TIME })])), 'the deadline moved later');
    refused(await as(ALICE).commit(batchOf([update('savings_goals/g1', { commissionBeforeDeadlinePercent: 0, updatedAt: SERVER_TIME })])), 'a rate changed');
    refused(await as(ALICE).commit(batchOf([update('savings_goals/g1', { commissionPercentApplied: 0, commissionRule: 'flat', updatedAt: SERVER_TIME })])), 'the paid commission (the admin\'s)');
    allowed(await as(ALICE).commit(batchOf([update('savings_goals/g1', { name: 'Trip 2', updatedAt: SERVER_TIME })])));
    // A goal with a deadline in a region without F84 rates: its deadline moves as before.
    await rates({ before: null, after: null });
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g2'))));
    allowed(await as(ALICE).commit(batchOf([update('savings_goals/g2', { deadline: later(90 * day), updatedAt: SERVER_TIME })])));
  });

  it('a goal without the rates: the single rate, and its records without F84\'s fields', async () => {
    await rates({ before: null, after: null });
    allowed(await as(ALICE).commit(batchOf(createGoal(ALICE, 'g1'))));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 20000))));
    refused(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { pct: 1, record: { commissionPercent: 1, commissionRule: 'flat' } }))), 'F84\'s fields on a goal without the rates');
    allowed(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000, { pct: 1 }))));
  });

  it('a group goal\'s request carries no rate (the admin records it when paying)', async () => {
    allowed(await as(BOB).commit(batchOf(createGoal(BOB, 'g2', { extra: F84, invitedIds: [ALICE] }))));
    allowed(await as(ALICE).commit(batchOf([update('savings_goals/g2', { invitedIds: [], memberIds: union(ALICE), updatedAt: SERVER_TIME })])));
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g2', 4000))));
    const rid = newKey();
    const req = { id: rid, goalId: 'g2', userId: ALICE, amount: 1000, currency: 'XAF', destination: { method: 'wallet', accountId: walletId(ALICE) }, createdAt: SERVER_TIME, status: 'requested' };
    refused(await as(ALICE).commit(batchOf([create(`savings_withdrawals/${rid}`, { ...req, commissionPercent: 5, commissionRule: 'before_deadline' })])), 'a rate on a request');
    allowed(await as(ALICE).commit(batchOf([create(`savings_withdrawals/${rid}`, req)])));
    denied(await as(MALLORY).commit(batchOf(soloWithdraw(MALLORY, 'g2', 1000, { pct: 5 }))), 'a stranger');
  });
});
