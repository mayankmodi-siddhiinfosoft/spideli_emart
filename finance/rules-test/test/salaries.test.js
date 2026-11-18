// A professional tontine's salaries (SalaryWrites, member_salaries) and its
// blacklist (tontine_blacklist): before these rules, only Spideli could read
// or write either, so declaring, confirming and reading were refused for
// every customer.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, ALICE, BOB, CAROL, MALLORY, batchOf, rawBatchOf, create, update, seed, read, SERVER_TIME } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

// ALICE is the company (the HR administrator, not a member); BOB and CAROL are employees.
const tontine = (id, { type = 'professional', adminIds = [ALICE], memberIds = [BOB, CAROL], currency = 'XAF' } = {}) => ({
  id, name: 'Staff', currency, contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active',
  type, sponsorId: ALICE, adminIds, memberIds, currentCycle: 1, potAccountId: `tontine_${id}`, createdBy: ALICE, createdAt: new Date(), updatedAt: new Date(),
});

// SalaryWrites.declare (a full set: a declaration again replaces it).
const declare = (tid, uid, { monthlySalary = 450000, currency = 'XAF', ...extra } = {}) =>
  rawBatchOf([create(`member_salaries/${tid}_${uid}`, { tontineId: tid, userId: uid, monthlySalary, currency, declaredAt: SERVER_TIME, confirmedBy: null, confirmedAt: null, ...extra })]);

// SalaryWrites.confirm.
const confirm = (tid, uid, by, extra = {}) => rawBatchOf([update(`member_salaries/${tid}_${uid}`, { confirmedBy: by, confirmedAt: SERVER_TIME, ...extra })]);

describe('professional tontine salaries', () => {
  beforeEach(async () => {
    await setUp();
    await seed({ 'tontines/pro': tontine('pro'), 'tontines/grp': tontine('grp', { type: 'group', adminIds: [BOB], memberIds: [BOB, CAROL] }) });
  });

  it('a member declares their own salary, in the tontine\'s currency', async () => {
    allowed(await as(BOB).commit(declare('pro', BOB)), 'an employee declares');
    const s = await read('member_salaries/pro_bob');
    assert.equal(s.monthlySalary, 450000);
    assert.equal(s.confirmedBy, null);
    refused(await as(CAROL).commit(declare('pro', BOB)), 'for someone else');
    refused(await as(MALLORY).commit(declare('pro', MALLORY)), 'not a member');
    refused(await as(ALICE).commit(declare('pro', ALICE)), 'the HR administrator is not a member');
    refused(await as(CAROL).commit(declare('grp', CAROL)), 'a group tontine has no salaries');
    refused(await as(CAROL).commit(declare('pro', CAROL, { monthlySalary: 0 })), 'nothing');
    refused(await as(CAROL).commit(declare('pro', CAROL, { monthlySalary: 1000.5 })), 'not whole minor units');
    refused(await as(CAROL).commit(declare('pro', CAROL, { currency: 'EUR' })), 'another currency');
    refused(await as(CAROL).commit(declare('pro', CAROL, { confirmedBy: CAROL, confirmedAt: SERVER_TIME })), 'confirmed by themselves');
    refused(await as(CAROL).commit(declare('pro', CAROL, { declaredAt: new Date(Date.now() - 86400000) })), 'an earlier date');
    refused(await as(CAROL).commit(declare('pro', CAROL, { note: 'x' })), 'another field');
    refused(await as(CAROL).commit(rawBatchOf([create('member_salaries/other_carol', { tontineId: 'pro', userId: CAROL, monthlySalary: 1, currency: 'XAF', declaredAt: SERVER_TIME, confirmedBy: null, confirmedAt: null })])), 'under another id');
  });

  it('the HR administrator confirms it once; a new declaration needs a new confirmation', async () => {
    allowed(await as(BOB).commit(declare('pro', BOB)));
    refused(await as(BOB).commit(confirm('pro', BOB, BOB)), 'the member confirms their own');
    refused(await as(CAROL).commit(confirm('pro', BOB, CAROL)), 'another member');
    refused(await as(MALLORY).commit(confirm('pro', BOB, MALLORY)), 'a stranger');
    refused(await as(ALICE).commit(confirm('pro', BOB, BOB)), 'in someone else\'s name');
    refused(await as(ALICE).commit(confirm('pro', BOB, ALICE, { monthlySalary: 900000 })), 'changing the salary');
    allowed(await as(ALICE).commit(confirm('pro', BOB, ALICE)), 'the HR administrator');
    assert.equal((await read('member_salaries/pro_bob')).confirmedBy, ALICE);
    refused(await as(ALICE).commit(confirm('pro', BOB, ALICE)), 'confirmed twice');
    refused(await as(BOB).commit(rawBatchOf([update('member_salaries/pro_bob', { monthlySalary: 900000 })])), 'a raise kept confirmed');
    allowed(await as(BOB).commit(declare('pro', BOB, { monthlySalary: 500000 })), 'declared again');
    const s = await read('member_salaries/pro_bob');
    assert.deepEqual([s.monthlySalary, s.confirmedBy, s.confirmedAt], [500000, null, null]);
    allowed(await as(ALICE).commit(confirm('pro', BOB, ALICE)), 'confirmed again');
    refused(await as(ALICE).commit(rawBatchOf([{ path: 'member_salaries/pro_bob', op: 'delete' }])), 'deleted');
  });

  it('the member and the tontine\'s admins read them; nobody else', async () => {
    allowed(await as(BOB).commit(declare('pro', BOB)));
    allowed(await as(CAROL).commit(declare('pro', CAROL)));
    allowed(await as(BOB).get('member_salaries/pro_bob'), 'their own');
    // One not declared yet (FinanceGroupService.mySalary): not found, not refused.
    assert.equal((await as(CAROL).get('member_salaries/pro_carol_none')).status, 404);
    allowed(await as(ALICE).get('member_salaries/pro_bob'), 'the HR administrator');
    denied(await as(CAROL).get('member_salaries/pro_bob'), 'another member');
    denied(await as(MALLORY).get('member_salaries/pro_bob'), 'a stranger');
    const all = await as(ALICE).query('member_salaries', { where: [['tontineId', '==', 'pro']] });
    allowed(all, 'tontineSalaries');
    assert.equal(all.docs.length, 2);
    denied(await as(BOB).query('member_salaries', { where: [['tontineId', '==', 'pro']] }), 'a member lists everyone\'s');
    allowed(await as(BOB).query('member_salaries', { where: [['tontineId', '==', 'pro'], ['userId', '==', BOB]] }), 'a member lists their own');
  });
});

describe('tontine blacklist', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      'tontines/pro': tontine('pro'),
      'tontine_blacklist/pro_carol': { tontineId: 'pro', userId: CAROL, displayName: 'Carol', loanId: 'l1', since: new Date() },
    });
  });

  it('the tontine\'s members and admins read it; only Spideli writes it', async () => {
    for (const who of [ALICE, BOB, CAROL]) {
      const r = await as(who).query('tontine_blacklist', { where: [['tontineId', '==', 'pro']] });
      allowed(r, `FinanceGroupService.blacklist as ${who}`);
      assert.equal(r.docs.length, 1);
    }
    allowed(await as(BOB).get('tontine_blacklist/pro_carol'));
    denied(await as(MALLORY).get('tontine_blacklist/pro_carol'), 'a stranger');
    denied(await as(MALLORY).query('tontine_blacklist', { where: [['tontineId', '==', 'pro']] }), 'a stranger lists it');
    denied(await as(ALICE).commit(batchOf([create('tontine_blacklist/pro_bob', { tontineId: 'pro', userId: BOB, displayName: 'Bob', loanId: 'l2', since: new Date() })])), 'an admin adds someone');
    denied(await as(CAROL).commit(rawBatchOf([{ path: 'tontine_blacklist/pro_carol', op: 'delete' }])), 'the member removes themselves');
  });
});
