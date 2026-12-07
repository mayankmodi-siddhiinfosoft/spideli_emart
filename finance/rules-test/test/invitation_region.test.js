// F36 review, finding 1: a tontine invitation (tontine_members/{tontineId}_{uid},
// status invited) may carry its tontine's regionId, written by whoever invites
// (they read the tontine; the invitee cannot), so the app asks the switch of
// the TONTINE's region before the invitee accepts. Three writes may add it:
// the invitation, the invitation again after a decline, and F32's invitation
// again with new terms; each only with the tontine's own regionId (missing
// stays allowed: older apps). Nothing else adds or changes it: the invitee's
// answer, a role change, a payout position, the removal at a cancellation.
// Joining still follows the tontine's switch (services_on_off.test.js).

import { describe, it, beforeEach } from 'node:test';
import { readFileSync } from 'node:fs';
import {
  setUp, seed, seedRaw, as, ALICE, BOB, CAROL, batchOf, create, update, read, dbl, union, DELETE, baseDocs, regionSettings, poolFields, SERVER_TIME, REGION, OTHER_REGION, RULES_FILE,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

// A refused batch: the emulator evaluates every rule of its writes, and
// loan_applications' update rule and the admin wildcard always run out of
// expressions there (services_on_off.test.js); those messages say nothing of
// the refusal. Any other limit message is a write over the limit.
const RULE_LINES = readFileSync(RULES_FILE, 'utf8').split('\n');
const lineOf = (text) => RULE_LINES.findLastIndex((l) => l.includes(text)) + 1;
const NOT_THE_REFUSAL = new RegExp(
  `Unable to evaluate the expression as the maximum of 1000 expressions to evaluate has been reached\\. for '(update|create)' @ L(${lineOf('fLoanUpdateOk(loanId);')}|${lineOf('allow read, write: if isAdmin();')})\\b`, 'g');

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body).replace(NOT_THE_REFUSAL, ''), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const NOW = new Date('2026-12-01T10:00:00.000Z');
const settings = baseDocs()[`finance_settings/${REGION}_tontines`];
const R = { regionId: REGION };
const WRONG = { regionId: OTHER_REGION };

// ---- a forming tontine tn of Alice (seed() gives it REGION) ----
const tontine = (extra = {}) => ({ id: 'tn', name: 'Club', description: '', rules: 'Be on time', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 3, payoutOrderMethod: 'fixed', startDate: NOW, status: 'forming', type: 'group', adminIds: [ALICE], memberIds: [ALICE], currentCycle: 0, potAccountId: 'tontine_tn', createdBy: ALICE, createdAt: NOW, ...extra });
/** TontineWrites.invite's document; [extra]: the regionId the app adds. */
const inviteData = (uid, extra = {}) => ({
  id: `tn_${uid}`, tontineId: 'tn', tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: ALICE, invitedByName: ALICE,
  contributionAmount: 5000, currency: 'XAF', frequency: 'monthly', membersLimit: 3, startDate: NOW, rules: 'Be on time', payoutOrderMethod: 'fixed', ...extra,
});
const invite = (uid, extra) => create(`tontine_members/tn_${uid}`, { ...inviteData(uid, extra), invitedAt: SERVER_TIME, createdAt: SERVER_TIME });
const inviteAgain = (uid, extra) => update(`tontine_members/tn_${uid}`, { ...inviteData(uid, extra), invitedAt: SERVER_TIME });
const stored = (uid, status, extra = {}) => ({ [`tontine_members/tn_${uid}`]: { ...inviteData(uid, extra), status, invitedAt: NOW, createdAt: NOW, ...(status === 'invited' ? {} : { respondedAt: NOW }) } });
const join = (uid, extra = {}) => [
  update(`tontine_members/tn_${uid}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME, ...extra }),
  update('tontines/tn', { memberIds: union(uid), updatedAt: SERVER_TIME }),
];
const decline = (uid, extra = {}) => [update(`tontine_members/tn_${uid}`, { status: 'declined', respondedAt: SERVER_TIME, ...extra })];

// ---- F32: f1 forming, Bob active, Carol invited; the contribution 1,000 -> 1,500 ----
const START = new Date('2027-01-01T00:00:00Z');
const f1Member = (uid, status) => ({
  id: `f1_${uid}`, tontineId: 'f1', tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'member', status, invitedBy: ALICE, contributionAmount: 1000, currency: 'XAF',
  frequency: 'monthly', membersLimit: 5, startDate: START, rules: '', payoutOrderMethod: 'fixed', commissionPercent: dbl(0), invitedAt: NOW, createdAt: NOW,
  ...(status === 'active' ? { respondedAt: NOW, joinedAt: NOW } : {}),
});
const f1 = (extra = {}) => ({
  'tontines/f1': { id: 'f1', name: 'Club', description: '', rules: '', currency: 'XAF', contributionAmount: 1000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', startDate: START, status: 'forming', type: 'group', adminIds: [ALICE], memberIds: [ALICE, BOB], currentCycle: 0, potAccountId: 'tontine_f1', commissionPercent: dbl(0), createdBy: ALICE, createdAt: NOW, updatedAt: NOW, ...extra },
  'tontine_members/f1_alice': { id: 'f1_alice', tontineId: 'f1', tontineName: 'Club', userId: ALICE, displayName: ALICE, email: '', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: NOW, createdAt: NOW },
  'tontine_members/f1_bob': f1Member(BOB, 'active'),
  'tontine_members/f1_carol': f1Member(CAROL, 'invited'),
});
let nChange = 0;
/** TontineWrites.modify: the tontine (termsVersion 2), its change record, Bob and Carol invited again ([bob] / [carol]: what the app adds to each). */
function modify({ bob = {}, carol = {} } = {}) {
  const cid = `chg_${++nChange}_${Date.now()}`;
  const refreshed = {
    status: 'invited', role: 'member', reinvitedAt: SERVER_TIME, termsVersion: 2, tontineName: 'Club', contributionAmount: 1500, currency: 'XAF', frequency: 'monthly', membersLimit: 5,
    startDate: START, rules: '', payoutOrderMethod: 'fixed', commissionPercent: dbl(0), penaltyAmount: 0, penaltyGraceDays: 0,
  };
  return [
    update('tontines/f1', { contributionAmount: 1500, termsVersion: 2, memberIds: [ALICE], adminIds: [ALICE], updatedAt: SERVER_TIME }),
    create(`tontine_changes/${cid}`, { id: cid, tontineId: 'f1', changedBy: ALICE, createdAt: SERVER_TIME, termsChanged: true, changes: [{ field: 'contributionAmount', from: 1000, to: 1500 }] }),
    update('tontine_members/f1_bob', { ...refreshed, ...bob }),
    update('tontine_members/f1_carol', { ...refreshed, ...carol }),
  ];
}

describe('A tontine invitation carries its tontine\'s regionId', () => {
  beforeEach(async () => {
    await setUp();
    await seed(regionSettings(REGION, { tontines: settings }));
  });

  it('the invitation: with the tontine\'s regionId or without; never another one', async () => {
    await seed({ 'tontines/tn': tontine() });
    assert.equal((await read('tontines/tn')).regionId, REGION);
    refused(await as(ALICE).commit(batchOf([invite(BOB, WRONG)])), 'another region\'s id');
    refused(await as(ALICE).commit(batchOf([invite(BOB, { regionId: '' })])), 'an empty one on a tontine with a region');
    refused(await as(ALICE).commit(batchOf([invite(BOB, { regionId: null })])), 'null');
    allowed(await as(ALICE).commit(batchOf([invite(BOB, R)])), 'the tontine\'s');
    assert.equal((await read(`tontine_members/tn_${BOB}`)).regionId, REGION);
    allowed(await as(ALICE).commit(batchOf([invite(CAROL)])), 'without (an older app)');
  });

  it('the invitation to a tontine without regionId: none, or \'\'', async () => {
    await seedRaw({ 'tontines/tn': tontine() });
    assert.equal('regionId' in (await read('tontines/tn')), false);
    refused(await as(ALICE).commit(batchOf([invite(BOB, R)])), 'a regionId the tontine does not have');
    allowed(await as(ALICE).commit(batchOf([invite(BOB, { regionId: '' })])), '\'\'');
    allowed(await as(ALICE).commit(batchOf([invite(CAROL)])), 'none');
  });

  it('invited again after a decline: with the tontine\'s regionId or without; never another one', async () => {
    await seed({ 'tontines/tn': tontine(), ...stored(BOB, 'declined'), ...stored(CAROL, 'declined', R) });
    refused(await as(ALICE).commit(batchOf([inviteAgain(BOB, WRONG)])), 'another region\'s id');
    refused(await as(ALICE).commit(batchOf([inviteAgain(CAROL, WRONG)])), 'its regionId changed to another');
    allowed(await as(ALICE).commit(batchOf([inviteAgain(BOB, R)])), 'the tontine\'s, added');
    assert.equal((await read(`tontine_members/tn_${BOB}`)).regionId, REGION);
    allowed(await as(ALICE).commit(batchOf([inviteAgain(CAROL)])), 'without (it keeps the tontine\'s)');
    await seed({ ...stored(BOB, 'declined') });
    allowed(await as(ALICE).commit(batchOf([inviteAgain(BOB)])), 'without, none before');
    assert.equal('regionId' in (await read(`tontine_members/tn_${BOB}`)), false);
  });

  it('F32: invited again with new terms, an active member and an invited one: with the tontine\'s regionId or without; never another one', async () => {
    await seed(f1());
    refused(await as(ALICE).commit(batchOf(modify({ bob: WRONG, carol: R }))), 'the active member with another region\'s id');
    refused(await as(ALICE).commit(batchOf(modify({ bob: R, carol: WRONG }))), 'the invited one with another region\'s id');
    refused(await as(ALICE).commit(batchOf(modify({ bob: { regionId: '' }, carol: R }))), 'an empty one');
    allowed(await as(ALICE).commit(batchOf(modify({ bob: R, carol: R }))), 'both with the tontine\'s');
    assert.deepEqual([(await read('tontine_members/f1_bob')).regionId, (await read('tontine_members/f1_carol')).regionId], [REGION, REGION]);
    await seed(f1());
    allowed(await as(ALICE).commit(batchOf(modify())), 'both without (an older app)');
    await seed(f1());
    allowed(await as(ALICE).commit(batchOf(modify({ carol: R }))), 'one with, one without');
    // (A tontine without regionId is not modified at all, with or without
    // the field: the tontine update reads its region's settings. Same before.)
  });

  it('the invitee neither adds nor changes nor removes the regionId when accepting or declining', async () => {
    await seed({ 'tontines/tn': tontine(), ...stored(BOB, 'invited', R), ...stored(CAROL, 'invited') });
    refused(await as(BOB).commit(batchOf(join(BOB, WRONG))), 'accepting, changed');
    refused(await as(BOB).commit(batchOf(join(BOB, { regionId: DELETE }))), 'accepting, removed');
    refused(await as(CAROL).commit(batchOf(join(CAROL, R))), 'accepting, added (even the tontine\'s)');
    refused(await as(BOB).commit(batchOf(decline(BOB, WRONG))), 'declining, changed');
    refused(await as(CAROL).commit(batchOf(decline(CAROL, R))), 'declining, added');
    allowed(await as(BOB).commit(batchOf(join(BOB))), 'accepting as before');
    assert.equal((await read(`tontine_members/tn_${BOB}`)).regionId, REGION);
    allowed(await as(CAROL).commit(batchOf(decline(CAROL))), 'declining as before');
  });

  it('an administrator does not add it with a role change, a payout position or the removal at a cancellation; nor the creator on its own membership', async () => {
    const bob = { [`tontine_members/tn_${BOB}`]: { ...inviteData(BOB), status: 'active', respondedAt: NOW, joinedAt: NOW, invitedAt: NOW, createdAt: NOW } };
    await seed({ 'tontines/tn': tontine({ adminIds: [ALICE, BOB], memberIds: [ALICE, BOB] }), ...bob });
    const role = (extra) => [update(`tontine_members/tn_${BOB}`, { role: 'admin', updatedAt: SERVER_TIME, ...extra })];
    refused(await as(ALICE).commit(batchOf(role(R))), 'a role change with it');
    allowed(await as(ALICE).commit(batchOf(role())), 'the role change alone');
    const position = (extra) => [update(`tontine_members/tn_${BOB}`, { payoutPosition: 2, updatedAt: SERVER_TIME, ...extra })];
    refused(await as(ALICE).commit(batchOf(position(R))), 'a payout position with it');
    allowed(await as(ALICE).commit(batchOf(position())), 'the payout position alone');
    // The creator cancels: Carol's open invitation removed.
    await seed({ 'tontines/tn': tontine(), ...stored(CAROL, 'invited') });
    const cancel = (extra) => [
      update('tontines/tn', { status: 'cancelled', cancelledAt: SERVER_TIME, cancelledBy: ALICE, updatedAt: SERVER_TIME }),
      update(`tontine_members/tn_${CAROL}`, { status: 'removed', removedAt: SERVER_TIME, ...extra }),
    ];
    refused(await as(ALICE).commit(batchOf(cancel(R))), 'the removal with it');
    allowed(await as(ALICE).commit(batchOf(cancel())), 'the removal alone');
    // The creator's own admin membership, in the batch that creates the tontine.
    const own = (extra) => [
      create('tontines/t2', { ...tontine({ id: 't2', potAccountId: 'tontine_t2' }), createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create('financial_accounts/tontine_t2', { ...poolFields('tontine_pot', 't2', 'XAF'), id: 'tontine_t2', balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create(`tontine_members/t2_${ALICE}`, { id: `t2_${ALICE}`, tontineId: 't2', tontineName: 'Club', userId: ALICE, displayName: ALICE, email: '', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: SERVER_TIME, createdAt: SERVER_TIME, ...extra }),
    ];
    refused(await as(ALICE).commit(batchOf(own(R))), 'the creator\'s membership with it');
    allowed(await as(ALICE).commit(batchOf(own())), 'the creator\'s membership as before');
  });
});
