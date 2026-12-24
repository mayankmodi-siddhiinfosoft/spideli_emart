// F32 (APP-SPEC-F32-MODIFY-DELETE-TONTINE sections 3 and 6): the creator
// modifies a forming tontine (a name told only; new terms: every member
// invited again), or deletes it (cancelled, invitations removed). Batches
// are built as the app builds them (TontineWrites); each test breaks one thing.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, CAROL, DAVE, MALLORY, batchOf, create, update, patch, without, read, dbl, union, DELETE,
  poolFields, baseDocs, regionSettings, SERVER_TIME, REGION,
} from '../lib/fixtures.js';
import { Batch, admin } from '../lib/firestore-rest.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const settings = baseDocs()[`finance_settings/${REGION}_tontines`];
const setTontines = (extra) => seed(regionSettings(REGION, { tontines: { ...settings, ...extra } }));
const TERMS = ['contributionAmount', 'potAmount', 'durationCycles', 'frequency', 'startDate', 'payoutOrderMethod', 'penaltyAmount', 'rules', 'membersLimit'];
const T = 'f1';

// ---- the app's writes -------------------------------------------------------

function createTontine(uid, tid, terms = {}) {
  return [
    create(`tontines/${tid}`, {
      id: tid, name: 'Club', description: '', rules: '', currency: 'XAF', contributionAmount: 1000, frequency: 'monthly', membersLimit: 5,
      payoutOrderMethod: 'fixed', startDate: new Date('2027-01-01T00:00:00Z'), status: 'forming', type: 'group', adminIds: [uid], memberIds: [uid], currentCycle: 0,
      potAccountId: `tontine_${tid}`, commissionPercent: dbl(0), ...terms, createdBy: uid, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    create(`tontine_members/${tid}_${uid}`, { id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: SERVER_TIME, createdAt: SERVER_TIME }),
    create(`financial_accounts/tontine_${tid}`, { ...poolFields('tontine_pot', tid, 'XAF'), id: `tontine_${tid}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}

/** The terms an invitation copies (TontineWrites.invite), F32 termsVersion included when the tontine has one. */
const copied = (t) => ({
  contributionAmount: t.contributionAmount, currency: t.currency, frequency: t.frequency, membersLimit: t.membersLimit, startDate: t.startDate, rules: t.rules,
  payoutOrderMethod: t.payoutOrderMethod, commissionPercent: dbl(0),
  ...(t.potAmount === undefined ? {} : { potAmount: t.potAmount, durationCycles: t.durationCycles }),
  ...(t.termsVersion > 1 ? { termsVersion: t.termsVersion } : {}),
  ...(t.penaltyAmount === undefined ? {} : { penaltyAmount: t.penaltyAmount }),
});
/** TontineWrites.modify's refresh of a member, exactly as the app writes it. */
const refreshed = (t) => ({
  status: 'invited', role: 'member', reinvitedAt: SERVER_TIME, termsVersion: t.termsVersion, tontineName: t.name, contributionAmount: t.contributionAmount, currency: t.currency,
  frequency: t.frequency, membersLimit: t.membersLimit, startDate: t.startDate, rules: t.rules, payoutOrderMethod: t.payoutOrderMethod, commissionPercent: dbl(t.commissionPercent ?? 0),
  penaltyAmount: t.penaltyAmount ?? 0, penaltyGraceDays: t.penaltyGraceDays ?? 0,
  ...(t.potAmount === undefined ? {} : { potAmount: t.potAmount, durationCycles: t.durationCycles }),
  ...(t.previousTontineId === undefined ? {} : { previousTontineId: t.previousTontineId, round: t.round }),
});
const invite = (t, uid) => create(`tontine_members/${t.id}_${uid}`, {
  id: `${t.id}_${uid}`, tontineId: t.id, tontineName: t.name, userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: t.createdBy, invitedByName: t.createdBy,
  ...copied(t), invitedAt: SERVER_TIME, createdAt: SERVER_TIME,
});
const join = (tid, uid) => [
  update(`tontine_members/${tid}_${uid}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }),
  update(`tontines/${tid}`, { memberIds: union(uid), updatedAt: SERVER_TIME }),
];

let nChange = 0;
/**
 * TontineWrites.modify (one transaction): the tontine, one tontine_changes
 * record and, when a term changes, termsVersion + 1, memberIds back to the
 * creator and every member but the creator (active or invited) invited
 * again with the new terms.
 */
async function modify(uid, tid, changes) {
  const t = await read(`tontines/${tid}`);
  const terms = Object.keys(changes).some((k) => TERMS.includes(k));
  const v = (t.termsVersion ?? 1) + 1;
  const after = Object.fromEntries(Object.entries({ ...t, ...changes, ...(terms ? { termsVersion: v } : {}) }).filter(([, x]) => x !== DELETE));
  const cid = `chg_${++nChange}_${Date.now()}`;
  const writes = [
    update(`tontines/${tid}`, { ...changes, ...(terms ? { termsVersion: v, memberIds: t.memberIds.includes(t.createdBy) ? [t.createdBy] : [], adminIds: [t.createdBy] } : {}), updatedAt: SERVER_TIME }),
    create(`tontine_changes/${cid}`, { id: cid, tontineId: tid, changedBy: uid, createdAt: SERVER_TIME, termsChanged: terms, changes: Object.entries(changes).map(([field, to]) => ({ field, from: t[field] ?? null, to })) }),
  ];
  if (terms) {
    const { docs } = await admin.query('tontine_members', { where: [['tontineId', '==', tid]] });
    for (const m of docs.filter((m) => m.userId !== t.createdBy && ['active', 'invited'].includes(m.status))) {
      writes.push(update(`tontine_members/${m.id}`, refreshed(after)));
    }
  }
  return { cid, writes };
}

/** TontineWrites.cancel (one transaction): cancelled, its open invitations removed. */
async function cancel(uid, tid, { reason } = {}) {
  const { docs } = await admin.query('tontine_members', { where: [['tontineId', '==', tid]] });
  return [
    update(`tontines/${tid}`, { status: 'cancelled', cancelledAt: SERVER_TIME, cancelledBy: uid, ...(reason === undefined ? {} : { cancelReason: reason }), updatedAt: SERVER_TIME }),
    ...docs.filter((m) => m.status === 'invited').map((m) => update(`tontine_members/${m.id}`, { status: 'removed', removedAt: SERVER_TIME })),
  ];
}

/** Section 7.1: contribution 1,000, Bob and Carol invited, Bob accepted. */
async function formingWithMembers(tid = T, terms = {}) {
  allowed(await as(ALICE).commit(batchOf(createTontine(ALICE, tid, terms))), 'create');
  const t = await read(`tontines/${tid}`);
  allowed(await as(ALICE).commit(batchOf([invite(t, BOB), invite(t, CAROL)])), 'invite');
  allowed(await as(BOB).commit(batchOf(join(tid, BOB))), 'Bob accepts');
}

const member = (uid, tid = T) => read(`tontine_members/${tid}_${uid}`);

describe('F32: modifying a forming tontine', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines({ pot: { enabled: true }, restart: { enabled: true }, penalty: { enabled: true, graceDays: 0, max: { XAF: 2000 } } });
    await formingWithMembers();
  });

  it('a new name only: Bob stays a member, nothing to accept again', async () => {
    const m = await modify(ALICE, T, { name: 'Family club' });
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, (d) => ({ ...d, termsVersion: 2 })))), 'termsVersion moved for a name');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, (d) => ({ ...d, memberIds: [ALICE] })))), 'members dropped for a name');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_changes/${m.cid}`, (d) => ({ ...d, termsChanged: true })))), 'termsChanged for a name');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, (d) => ({ ...d, name: '' })))), 'an empty name');
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    const t = await read(`tontines/${T}`);
    assert.deepEqual([t.name, t.memberIds, t.termsVersion, (await member(BOB)).status], ['Family club', [ALICE, BOB], undefined, 'active']);
    assert.equal((await read(`tontine_changes/${m.cid}`)).termsChanged, false);
  });

  it('the contribution 1,000 -> 1,500: Bob and Carol invited again (termsVersion 2); Bob accepts again', async () => {
    const m = await modify(ALICE, T, { contributionAmount: 1500 });
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, ({ termsVersion, ...d }) => d))), 'termsVersion not moved');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, (d) => ({ ...d, termsVersion: 3 })))), 'termsVersion + 2');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, (d) => ({ ...d, memberIds: [ALICE, BOB] })))), 'Bob kept a member');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_members/${T}_${BOB}`, (d) => ({ ...d, contributionAmount: 1000 })))), 'Bob shown the old contribution');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_members/${T}_${BOB}`, (d) => ({ ...d, termsVersion: 1 })))), 'Bob\'s invitation on the old version');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_members/${T}_${BOB}`, (d) => ({ ...d, role: 'admin' })))), 'Bob made an admin with it');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_changes/${m.cid}`, (d) => ({ ...d, termsChanged: false })))), 'termsChanged false');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_changes/${m.cid}`, (d) => ({ ...d, changedBy: BOB })))), 'changedBy another');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_changes/${m.cid}`, (d) => ({ ...d, changes: [] })))), 'no change listed');
    refused(await as(ALICE).commit(batchOf(m.writes.filter((w) => w.path.startsWith('tontine_members/')))), 'invited again without a change of terms');
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    const t = await read(`tontines/${T}`);
    assert.deepEqual([t.contributionAmount, t.termsVersion, t.memberIds], [1500, 2, [ALICE]]);
    for (const uid of [BOB, CAROL]) {
      const d = await member(uid);
      assert.deepEqual([d.status, d.termsVersion, d.contributionAmount], ['invited', 2, 1500]);
    }
    assert.equal((await member(ALICE)).status, 'active');
    assert.equal((await read(`tontine_changes/${m.cid}`)).termsChanged, true);
    allowed(await as(BOB).commit(batchOf(join(T, BOB))), 'Bob accepts the new terms');
    // A new invitation carries the new termsVersion.
    refused(await as(ALICE).commit(batchOf(patch([invite(t, DAVE)], `tontine_members/${T}_${DAVE}`, ({ termsVersion, ...d }) => d))), 'a new invitation without termsVersion');
    allowed(await as(ALICE).commit(batchOf([invite(t, DAVE)])), 'with it');
  });

  it('an invitation on old terms is not accepted', async () => {
    const m = await modify(ALICE, T, { rules: 'Pay on the 5th' });
    allowed(await as(ALICE).commit(batchOf(without(m.writes, `tontine_members/${T}_${CAROL}`))), 'Carol\'s invitation left on version 1 (not provable)');
    refused(await as(CAROL).commit(batchOf(join(T, CAROL))), 'Carol accepting version 1 of version 2');
    allowed(await as(CAROL).commit(batchOf([update(`tontine_members/${T}_${CAROL}`, { status: 'declined', respondedAt: SERVER_TIME })])), 'declining it');
  });

  it('the new terms are checked as at the creation', async () => {
    const tryIt = async (changes, what) => refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, changes)).writes)), what);
    await tryIt({ contributionAmount: 900 }, 'below minContribution');
    await tryIt({ contributionAmount: 3333, potAmount: 10000, durationCycles: 3 }, '10,000 / 3');
    await tryIt({ potAmount: 9000 }, 'a pot without a duration');
    await tryIt({ membersLimit: 1 }, 'membersLimit 1');
    await tryIt({ membersLimit: 11 }, 'above maxMembers');
    await tryIt({ contributionAmount: 3000, potAmount: 18000, durationCycles: 6 }, 'more cycles than membersLimit, not whole rounds (6 for 5)');
    await tryIt({ frequency: 'weekly' }, 'a frequency the region does not offer');
    await tryIt({ penaltyAmount: 2500 }, 'above the penalty max');
    await tryIt({ currency: 'EUR' }, 'the currency');
    for (const f of [{ regionId: 'reg_x' }, { type: 'association' }, { sponsorId: ALICE }, { createdBy: BOB }, { potAccountId: 'x' }, { commissionPercent: 5 }, { penaltyGraceDays: 3 }, { previousTontineId: 'x' }, { round: 2 }, { status: 'active' }, { adminIds: [ALICE, BOB] }]) {
      await tryIt({ name: 'X', ...f }, `never modified: ${Object.keys(f)}`);
    }
    await tryIt({ contributionAmount: 3000, potAmount: 9000, durationCycles: 3 }, 'a pot added to a tontine without one');
    allowed(await as(ALICE).commit(batchOf((await modify(ALICE, T, { contributionAmount: 3000, penaltyAmount: 500 })).writes)), 'a contribution and a penalty');
  });

  it('a pot tontine keeps a pot (new values checked); a region that turned the pot or the penalty off blocks only those', async () => {
    await formingWithMembers('p1', { contributionAmount: 3000, potAmount: 9000, durationCycles: 3, penaltyAmount: 500 });
    const tryIt = async (changes) => as(ALICE).commit(batchOf((await modify(ALICE, 'p1', changes)).writes));
    refused(await tryIt({ potAmount: DELETE, durationCycles: DELETE }), 'the pot removed');
    refused(await tryIt({ potAmount: 12000 }), '12,000 / 3 with 3,000');
    refused(await tryIt({ contributionAmount: 3333, potAmount: 10000 }), '10,000 / 3');
    allowed(await tryIt({ contributionAmount: 4000, potAmount: 12000 }), '12,000 / 3 = 4,000');
    const p = (await read('tontine_members/p1_bob'));
    assert.deepEqual([p.potAmount, p.durationCycles, p.contributionAmount, p.penaltyAmount, p.termsVersion], [12000, 3, 4000, 500, 2]);
    await setTontines({ pot: { enabled: false }, restart: { enabled: true }, penalty: { enabled: true, graceDays: 0, max: { XAF: 100 } } });
    allowed(await tryIt({ name: 'Renamed' }), 'a name, the pot and the penalty no longer offered');
    allowed(await tryIt({ rules: 'New rules' }), 'other terms');
    refused(await tryIt({ contributionAmount: 5000, potAmount: 15000 }), 'a new pot while not offered');
    refused(await tryIt({ penaltyAmount: 400 }), 'a new penalty above the new max');
    allowed(await tryIt({ penaltyAmount: 100 }), 'within it');
  });

  it('an F23 administrator invited again becomes a member: adminIds back to the creator', async () => {
    await seed({ [`tontines/${T}`]: { ...(await read(`tontines/${T}`)), adminIds: [ALICE, BOB] }, [`tontine_members/${T}_${BOB}`]: { ...(await member(BOB)), role: 'admin' } });
    const m = await modify(ALICE, T, { contributionAmount: 1500 });
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, ({ adminIds, ...d }) => d))), 'Bob left an administrator');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontines/${T}`, (d) => ({ ...d, adminIds: [ALICE, BOB] })))), 'adminIds kept');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_members/${T}_${BOB}`, (d) => ({ ...d, role: 'admin' })))), 'Bob\'s role kept admin');
    refused(await as(ALICE).commit(batchOf(patch(m.writes, `tontine_members/${T}_${CAROL}`, (d) => ({ ...d, role: 'admin' })))), 'Carol made an admin');
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { name: 'X' })).writes.map((w) => (w.path === `tontines/${T}` ? { ...w, data: { ...w.data, adminIds: [ALICE] } } : w)))), 'administrators dropped with a name');
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    assert.deepEqual([(await read(`tontines/${T}`)).adminIds, (await member(BOB)).role, (await member(BOB)).status], [[ALICE], 'member', 'invited']);
    allowed(await as(BOB).commit(batchOf([update(`tontine_members/${T}_${BOB}`, { status: 'declined', respondedAt: SERVER_TIME })])), 'Bob declines: no longer an administrator');
  });

  it('a penalty added later: the region\'s max, the tontine\'s own grace days', async () => {
    await setTontines({ pot: { enabled: true }, restart: { enabled: true }, penalty: { enabled: true, graceDays: 3, max: { XAF: 2000 } } });
    assert.equal((await read(`tontines/${T}`)).penaltyGraceDays, undefined);
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { penaltyAmount: 2500 })).writes)), 'above the max');
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { penaltyAmount: 500, penaltyGraceDays: 3 })).writes)), 'the grace days changed with it');
    allowed(await as(ALICE).commit(batchOf((await modify(ALICE, T, { penaltyAmount: 500 })).writes)), 'region grace 3, the tontine\'s 0');
    await setTontines({ pot: { enabled: true }, restart: { enabled: true }, penalty: { enabled: false } });
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { penaltyAmount: 800 })).writes)), 'no longer offered');
    allowed(await as(ALICE).commit(batchOf((await modify(ALICE, T, { penaltyAmount: 0 })).writes)), 'removed');
  });

  it('a professional tontine (its HR administrator not a member): memberIds back to []', async () => {
    await seed({ 'tontines/pro1': { id: 'pro1', name: 'Staff', currency: 'XAF', contributionAmount: 1000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', rules: '', status: 'forming', type: 'professional', sponsorId: ALICE, adminIds: [ALICE], memberIds: [BOB], currentCycle: 0, createdBy: ALICE, createdAt: new Date() } });
    await seed({ 'tontine_members/pro1_bob': { id: 'pro1_bob', tontineId: 'pro1', userId: BOB, role: 'member', status: 'active', contributionAmount: 1000, currency: 'XAF', frequency: 'monthly', membersLimit: 5, rules: '', payoutOrderMethod: 'fixed' } });
    const m = await modify(ALICE, 'pro1', { contributionAmount: 2000 });
    refused(await as(ALICE).commit(batchOf(patch(m.writes, 'tontines/pro1', (d) => ({ ...d, memberIds: [ALICE] })))), 'the HR administrator made a member');
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    assert.deepEqual((await read('tontines/pro1')).memberIds, []);
  });

  it('a member reaches the limit: membersLimit not below the members', async () => {
    allowed(await as(CAROL).commit(batchOf(join(T, CAROL))));
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { membersLimit: 2 })).writes)), '2 for 3 members');
    allowed(await as(ALICE).commit(batchOf((await modify(ALICE, T, { membersLimit: 3 })).writes)), '3');
  });

  it('only its creator: another administrator neither modifies nor cancels', async () => {
    await seed({ [`tontines/${T}`]: { ...(await read(`tontines/${T}`)), adminIds: [ALICE, BOB] } });
    refused(await as(BOB).commit(batchOf((await modify(BOB, T, { name: 'Mine' })).writes)), 'Bob renames');
    refused(await as(BOB).commit(batchOf((await modify(BOB, T, { contributionAmount: 1500 })).writes)), 'Bob changes the terms');
    refused(await as(BOB).commit(batchOf(await cancel(BOB, T))), 'Bob cancels');
    refused(await as(MALLORY).commit(batchOf(await cancel(MALLORY, T))), 'a stranger cancels');
    const b = new Batch();
    b.update(`tontines/${T}`, { adminIds: union(CAROL), contributionAmount: 1500, updatedAt: SERVER_TIME });
    refused(await as(ALICE).commit(b), 'a new administrator with another contribution');
  });

  it('after the start: never', async () => {
    const t = await read(`tontines/${T}`);
    await seed({ [`tontines/${T}`]: { ...t, status: 'active', currentCycle: 1, startedAt: new Date() } });
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { name: 'Late' })).writes)), 'renamed after the start');
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { contributionAmount: 1500 })).writes)), 'new terms after the start');
    refused(await as(ALICE).commit(batchOf(await cancel(ALICE, T))), 'cancelled after the start');
    await seed({ [`tontines/${T}`]: { ...t, startedAt: new Date() } });
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { name: 'Late' })).writes)), 'forming with a startedAt');
  });

  it('the changes: read by members, the people invited and admins; never changed', async () => {
    const m = await modify(ALICE, T, { name: 'Read me' });
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    const path = `tontine_changes/${m.cid}`;
    allowed(await as(BOB).get(path), 'a member');
    allowed(await as(CAROL).get(path), 'invited');
    refused(await as(MALLORY).get(path), 'a stranger');
    for (const uid of [BOB, CAROL]) {
      const q = await as(uid).query('tontine_changes', { where: [['tontineId', '==', T]] });
      assert.ok(q.ok, `${uid} lists: ${q.status}`);
      assert.equal(q.docs.length, 1);
    }
    assert.ok(!(await as(MALLORY).query('tontine_changes', { where: [['tontineId', '==', T]] })).ok, 'a stranger lists');
    allowed(await as(CAROL).commit(batchOf([update(`tontine_members/${T}_${CAROL}`, { status: 'declined', respondedAt: SERVER_TIME })])));
    refused(await as(CAROL).get(path), 'declined: no longer');
    refused(await as(ALICE).commit(batchOf([update(path, { termsChanged: true })])), 'updated');
    const d = new Batch();
    d.delete(path);
    refused(await as(ALICE).commit(d), 'deleted');
    refused(await as(ALICE).commit(batchOf([create('tontine_changes/x1', { id: 'x1', tontineId: T, changedBy: ALICE, createdAt: SERVER_TIME, termsChanged: false, changes: [{ field: 'name' }] })])), 'without a modification');
  });
});

describe('F32: deleting (cancelling) a forming tontine', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines({ pot: { enabled: true }, restart: { enabled: true } });
    await formingWithMembers();
  });

  it('cancelled by its creator, the invitations removed; the document stays', async () => {
    const c = await cancel(ALICE, T, { reason: 'Not enough members' });
    refused(await as(ALICE).commit(batchOf(patch(c, `tontines/${T}`, (d) => ({ ...d, cancelledBy: BOB })))), 'cancelledBy another');
    refused(await as(ALICE).commit(batchOf(patch(c, `tontines/${T}`, (d) => ({ ...d, cancelReason: 'x'.repeat(501) })))), 'a reason of 501');
    refused(await as(ALICE).commit(batchOf(patch(c, `tontines/${T}`, (d) => ({ ...d, name: 'Gone' })))), 'renamed with it');
    refused(await as(ALICE).commit(batchOf(patch(c, `tontine_members/${T}_${CAROL}`, (d) => ({ ...d, status: 'declined' })))), 'Carol declined by Alice');
    refused(await as(ALICE).commit(batchOf(c.filter((w) => w.path.startsWith('tontine_members/')))), 'invitations removed without cancelling');
    allowed(await as(ALICE).commit(batchOf(c)));
    const t = await read(`tontines/${T}`);
    assert.deepEqual([t.status, t.cancelledBy, t.cancelReason, (await member(CAROL)).status, (await member(BOB)).status], ['cancelled', ALICE, 'Not enough members', 'removed', 'active']);
  });

  it('without a reason; with a pot account never opened', async () => {
    const b = new Batch();
    b.delete(`financial_accounts/tontine_${T}`);
    assert.ok((await admin.commit(b)).ok);
    allowed(await as(ALICE).commit(batchOf(await cancel(ALICE, T))));
  });

  it('refused with money in its pot', async () => {
    await seed({ [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 1000, normalSide: 'credit', status: 'active', lastTxId: '' } });
    refused(await as(ALICE).commit(batchOf(await cancel(ALICE, T))));
  });

  it('nothing is written on a cancelled tontine, and no client deletes a tontine', async () => {
    const d0 = new Batch();
    d0.delete(`tontines/${T}`);
    refused(await as(ALICE).commit(d0), 'a forming tontine deleted');
    allowed(await as(ALICE).commit(batchOf(await cancel(ALICE, T))));
    await seed({ [`tontine_members/${T}_${DAVE}`]: { id: `${T}_${DAVE}`, tontineId: T, userId: DAVE, role: 'member', status: 'invited', contributionAmount: 1000, currency: 'XAF', frequency: 'monthly', membersLimit: 5 } });
    const t = await read(`tontines/${T}`);
    refused(await as(ALICE).commit(batchOf((await modify(ALICE, T, { name: 'Back' })).writes)), 'renamed');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { status: 'forming', updatedAt: SERVER_TIME })])), 'back to forming');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { adminIds: union(BOB), updatedAt: SERVER_TIME }), update(`tontine_members/${T}_${BOB}`, { role: 'admin' })])), 'a new administrator');
    refused(await as(DAVE).commit(batchOf(join(T, DAVE))), 'an invitation accepted');
    refused(await as(DAVE).commit(batchOf([update(`tontine_members/${T}_${DAVE}`, { status: 'declined', respondedAt: SERVER_TIME })])), 'an invitation declined');
    refused(await as(ALICE).commit(batchOf([invite(t, MALLORY)])), 'a new invitation');
    refused(await as(ALICE).commit(batchOf([update(`tontines/${T}`, { status: 'active', currentCycle: 1, startedAt: SERVER_TIME, updatedAt: SERVER_TIME }), create(`tontine_cycles/${T}_1`, { id: `${T}_1`, tontineId: T, number: 1, beneficiaryUserId: ALICE, expectedAmount: 2000, collectedAmount: 0, currency: 'XAF', status: 'collecting', createdAt: SERVER_TIME })])), 'started');
    const d1 = new Batch();
    d1.delete(`tontines/${T}`);
    refused(await as(ALICE).commit(d1), 'a cancelled tontine deleted');
    allowed(await as(BOB).get(`tontines/${T}`), 'still read by a member (the app hides it)');
  });
});

describe('F32 with F31: a cancelled restart is restarted again', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines({ pot: { enabled: true }, restart: { enabled: true } });
    await seed({ 'tontines/old1': { id: 'old1', name: 'Old', currency: 'XAF', contributionAmount: 1000, membersLimit: 5, status: 'completed', type: 'group', adminIds: [ALICE], memberIds: [ALICE, BOB], createdBy: ALICE, createdAt: new Date() } });
  });

  it('old1_r2 cancelled, then old1_r3', async () => {
    const restart = (tid, round) => as(ALICE).commit(batchOf(createTontine(ALICE, tid, { previousTontineId: 'old1', round })));
    allowed(await restart('old1_r2', 2));
    refused(await restart('old1_r2', 2), 'old1_r2 again');
    allowed(await as(ALICE).commit(batchOf(await cancel(ALICE, 'old1_r2'))));
    refused(await restart('old1_r2', 2), 'the cancelled id again');
    refused(await restart('old1_r3', 2), 'round 2 under the id of round 3');
    refused(await restart('old1_r1', 1), 'round 1');
    allowed(await restart('old1_r3', 3), 'the next round');
    assert.equal((await read('tontines/old1_r3')).round, 3);
    assert.equal((await read('tontines/old1')).status, 'completed');
  });
});

describe('Client point 69 with F32: fewer places than cycles', () => {
  beforeEach(async () => {
    await setUp();
    await setTontines({ pot: { enabled: true }, restart: { enabled: true }, minContribution: { XAF: 250 }, maxMembers: 30 });
    await formingWithMembers('r1', { contributionAmount: 1000, potAmount: 3000, durationCycles: 12, membersLimit: 3 });
  });

  it('the places across the duration: the contribution recomputed, a change of terms (everyone invited again)', async () => {
    const tryIt = async (changes) => as(ALICE).commit(batchOf((await modify(ALICE, 'r1', changes)).writes));
    refused(await tryIt({ membersLimit: 4 }), '4 places keeping 1,000 (4 x 1,000 is not the pot)');
    refused(await tryIt({ membersLimit: 5, contributionAmount: 600 }), '12 cycles for 5 places: not whole rounds');
    refused(await tryIt({ durationCycles: 7 }), '7 cycles for 3 places');
    refused(await tryIt({ membersLimit: 12 }), '12 places keeping 1,000: the pot / the duration again (250)');
    allowed(await tryIt({ membersLimit: 4, contributionAmount: 750 }), '4 places: 750, 3 turns each');
    const t = await read('tontines/r1');
    assert.deepEqual([t.membersLimit, t.contributionAmount, t.termsVersion], [4, 750, 2]);
    assert.deepEqual(t.memberIds, [ALICE]);
    for (const uid of [BOB, CAROL]) {
      const d = await member(uid, 'r1');
      assert.deepEqual([d.status, d.termsVersion, d.membersLimit, d.contributionAmount], ['invited', 2, 4, 750]);
    }
    allowed(await tryIt({ durationCycles: 8 }), '8 cycles for 4 places: 750 still');
    allowed(await tryIt({ membersLimit: 8, contributionAmount: 375 }), '8 places, 8 cycles: F31, the pot / the duration');
    allowed(await tryIt({ membersLimit: 10 }), '10 places, 8 cycles: F31, 375 still');
    refused(await tryIt({ membersLimit: 2 }), '2 places for 8 cycles keeping 375');
    allowed(await tryIt({ membersLimit: 2, contributionAmount: 1500 }), '2 places: 1,500, 4 turns each');
    assert.equal((await read('tontines/r1')).termsVersion, 6);
  });

  it('an F31 tontine (as many places as cycles) moved to fewer places: whole rounds, the pot / the places', async () => {
    await formingWithMembers('r2', { contributionAmount: 1000, potAmount: 6000, durationCycles: 6, membersLimit: 6 });
    const tryIt = async (changes) => as(ALICE).commit(batchOf((await modify(ALICE, 'r2', changes)).writes));
    refused(await tryIt({ membersLimit: 3 }), '3 places keeping 1,000 (the pot / the duration)');
    refused(await tryIt({ membersLimit: 4, contributionAmount: 1500 }), '6 cycles for 4 places');
    allowed(await tryIt({ membersLimit: 3, contributionAmount: 2000 }), '3 places: 2,000, twice each');
    assert.deepEqual([(await member(BOB, 'r2')).contributionAmount, (await member(BOB, 'r2')).membersLimit], [2000, 3]);
  });
});
