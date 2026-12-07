// F25 (APP-SPEC-F25-LOAN-CENTRE-NO-VOTE, section 4): Loan Centre loans are
// published by the panel, without a vote. Who reads loan_offers, what the app
// may write on loan_offers and loan_applications (never 'funding',
// publishedAt, approvedBy, approvedAt), who lends (never the borrower nor the
// guarantor), and that no vote exists on them. Group loans as before.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, as, ALICE, BOB, CAROL, DAVE, EVE, MALLORY, Client, plan, batchOf, create, update, merge, patch, read, newKey,
  walletId, platformId, poolFields, walletDoc, gateway, SERVER_TIME, inc, WALLET, seed, union, later, day, dbl, DELETE, REGION, OTHER_REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const G = 'grp';
const L = 'centre1';
const app = `loan_applications/${L}`;
const offer = `loan_offers/${L}`;
const ADMIN = () => new Client('panel', { admin: true });

const FEES = {
  originationPercent: dbl(2), riskBand: 'poor', insurancePremiumPercent: dbl(5), insurerSharePercent: dbl(80),
  lenderCommissionPercent: dbl(10), lateFeePlatformSharePercent: dbl(50),
};
const CENTRE = { visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], votingEndsAt: null };
const GUARANTOR = { userId: CAROL, status: 'accepted', noteText: 'I agree', signatureName: 'Carol C', signaturePath: `loan_guarantors/${L}/${CAROL}/signature.png` };
// What the panel writes when it approves and publishes (section 2).
const PUBLISHED = () => ({ approvedBy: 'admin:7', approvedAt: new Date(), publishedAt: new Date() });

// Alice's Loan Centre loan, guaranteed by Carol; { ...GROUP }: the group's.
const GROUP = { visibility: 'group', groupId: G, groupName: 'Group', eligibleVoterIds: [BOB, CAROL], votingEndsAt: later(day), guarantor: undefined };
function seedLoan(status, extra = {}) {
  const data = {
    id: L, borrowerId: ALICE, ...CENTRE, anonymous: true, interestPercent: dbl(0), scoreBand: 'fair', guarantor: GUARANTOR, status, currency: 'XAF', amount: 20000,
    fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0, durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: '', lenderIds: [],
    votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: new Date(), updatedAt: new Date(), ...extra,
  };
  for (const k of Object.keys(data)) if (data[k] === undefined) delete data[k];
  return seed({ [app]: data });
}

// LoanPlans.offerCopy (the app's copy, merged).
const copy = (status, extra = {}) => ({
  loanId: L, groupId: '', visibility: 'public', amount: 20000, currency: 'XAF', durationMonths: 3, repaymentFrequency: 'monthly', interestPercent: dbl(0),
  purpose: 'business', scoreBand: 'fair', status, fundedAmount: 0, votes: { yes: 0, no: 0 }, votingEndsAt: null, createdAt: new Date(), updatedAt: SERVER_TIME, ...extra,
});
// A copy as stored; the panel's publication adds publishedAt.
const seedOffer = (status, extra = {}) => seed({ [offer]: { ...copy(status), updatedAt: new Date(), ...(status === 'funding' ? { publishedAt: new Date() } : {}), ...extra } });
const sync = (uid, status, extra = {}) => as(uid).commit(batchOf([merge(offer, copy(status, extra))]));
// LoanPlans.offerSync once published: funding, {fundedAmount, updatedAt}; later, {status, fundedAmount, updatedAt}.
const syncLater = (uid, data) => as(uid).commit(batchOf([update(offer, { ...data, updatedAt: SERVER_TIME })]));

async function fund(uid, amount, n = 1, { funding = WALLET } = {}) {
  const loan = await read(app);
  const id = `${L}_${uid}_${n}`;
  const last = loan.fundedAmount + amount >= loan.amount;
  const p = plan({
    type: 'loan_funding', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: `loan_${L}`, amount,
    newAccounts: loan.fundedAmount > 0 ? {} : { [`loan_${L}`]: poolFields('loan', L, 'XAF') },
    userIds: [uid], sourceKind: 'loan_fundings', sourceId: id, createdBy: uid, funding,
  });
  return [
    ...p.writes,
    create(`loan_fundings/${id}`, { id, loanId: L, lenderId: uid, borrowerId: loan.borrowerId, amount, currency: 'XAF', status: 'succeeded', funding: funding.method === 'wallet' ? 'wallet' : 'gateway', reference: p.reference, txId: p.txId, requestKey: newKey(), collected: 0, createdAt: SERVER_TIME }),
    update(app, { fundedAmount: loan.fundedAmount + amount, lenderIds: union(uid), ...(last ? { status: 'agreement_pending', fundedAt: SERVER_TIME } : {}), updatedAt: SERVER_TIME }),
    ...(last ? [create(`loan_agreements/${L}`, {
      loanId: L, borrowerId: loan.borrowerId, version: 1, principal: 20000, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: dbl(12), fee: 400,
      totalRepayable: 20600, latePenaltyPercent: dbl(5), durationMonths: 3, repaymentFrequency: 'monthly', terms: '',
      installments: [{ number: 1, amount: 6867, principal: 6667, interest: 200 }, { number: 2, amount: 6867, principal: 6667, interest: 200 }, { number: 3, amount: 6866, principal: 6666, interest: 200 }],
      createdAt: SERVER_TIME, acceptedAt: null,
    })] : []),
  ];
}

const vote = (uid, approve) => [
  create(`loan_votes/${L}_${uid}`, { loanId: L, voterId: uid, approve, comment: '', at: SERVER_TIME }),
  update(app, { [approve ? 'votes.yes' : 'votes.no']: inc(1), updatedAt: SERVER_TIME }),
];
const close = (status) => [update(app, { status, ...(status === 'rejected' ? { reason: 'vote' } : {}), votingClosedAt: SERVER_TIME, updatedAt: SERVER_TIME })];

describe('F25: Loan Centre loans without a vote', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`tontines/${G}`]: { id: G, name: 'Group', currency: 'XAF', contributionAmount: 5000, status: 'active', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], membersLimit: 10, currentCycle: 1, createdBy: ALICE, createdAt: new Date() },
      [`financial_accounts/${walletId(MALLORY)}`]: walletDoc(MALLORY, 'XAF', 50000),
      [`financial_accounts/${walletId(EVE)}`]: walletDoc(EVE, 'XAF', 50000),
    });
  });

  // ---- loan_offers: reads ----

  it('the list of published requests: every signed-in account, nobody else', async () => {
    await seedLoan('funding', PUBLISHED());
    await seedOffer('funding');
    const open = [['visibility', '==', 'public'], ['status', '==', 'funding']];
    const r = await as(MALLORY).query('loan_offers', { where: open });
    allowed(r);
    allowed(await as(MALLORY).query('loan_offers', { where: open, orderBy: [['publishedAt', 'desc']] }), 'newest first');
    allowed(await as(MALLORY).get(offer));
    const guest = new Client(null);
    denied(await guest.query('loan_offers', { where: open }), 'not signed in');
    denied(await guest.get(offer), 'not signed in');
    assert.equal('borrowerId' in (await read(offer)), false);
  });

  it('a request not published: its copy is the borrower\'s and the admin\'s, never listed by others', async () => {
    for (const status of ['guarantor_pending', 'submitted', 'under_review', 'voting', 'agreement_pending', 'active', 'rejected', 'cancelled']) {
      await seedLoan(status);
      await seedOffer(status);
      denied(await as(MALLORY).get(offer), status);
      allowed(await as(ALICE).get(offer), `${status}: the borrower`);
    }
    denied(await as(CAROL).get(offer), 'the guarantor (reads the loan itself)');
    allowed(await ADMIN().get(offer), 'the admin');
    allowed(await ADMIN().query('loan_offers', {}), 'the admin lists all');
    denied(await as(MALLORY).query('loan_offers', { where: [['visibility', '==', 'public']] }), 'every status');
    denied(await as(MALLORY).query('loan_offers', { where: [['visibility', '==', 'public'], ['status', '==', 'under_review']] }), 'another status');
    denied(await as(MALLORY).query('loan_offers', { where: [['status', '==', 'funding']] }), 'no visibility asked');
    denied(await as(MALLORY).query('loan_offers', {}), 'no filter');
    denied(await as(ALICE).query('loan_offers', { where: [['visibility', '==', 'public']] }), 'the borrower lists her loans from loan_applications');
    assert.equal((await as(MALLORY).get('loan_offers/none')).status, 404, 'a missing copy reads as missing');
  });

  it('the groups\' copies are read as before', async () => {
    await seedLoan('voting', GROUP);
    await seedOffer('voting', { visibility: 'group', groupId: G });
    allowed(await as(MALLORY).get(offer));
    allowed(await as(BOB).query('loan_offers', { where: [['groupId', '==', G]] }));
    allowed(await as(BOB).query('loan_offers', { where: [['visibility', '==', 'group'], ['status', '==', 'voting']] }));
    denied(await as(BOB).query('loan_offers', { where: [['groupId', '==', '']] }), 'the Loan Centre\'s, by the empty group');
  });

  // ---- loan_offers: the app's copy ----

  it('the app keeps the copy with its steps: the request, the guarantor\'s answer, the funding, the pay-out', async () => {
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    allowed(await sync(ALICE, 'guarantor_pending'), 'with the request');
    await seedLoan('submitted');
    allowed(await sync(CAROL, 'submitted'), 'the guarantor accepted');
    await seedLoan('cancelled');
    allowed(await sync(ALICE, 'cancelled'), 'the borrower cancelled');
    // Published by the panel, then part funded by Mallory.
    await seedLoan('funding', { ...PUBLISHED(), fundedAmount: 5000, lenderIds: [MALLORY] });
    await seedOffer('funding');
    denied(await syncLater(BOB, { fundedAmount: 5000 }), 'not part of the loan');
    allowed(await syncLater(MALLORY, { fundedAmount: 5000 }), 'funded in part: the status stays');
    const o = await read(offer);
    assert.ok(o.publishedAt, 'the panel\'s publishedAt stays');
    assert.deepEqual([o.status, o.fundedAmount, o.amount], ['funding', 5000, 20000]);
    await seedLoan('agreement_pending', { ...PUBLISHED(), fundedAmount: 20000, lenderIds: [MALLORY] });
    allowed(await syncLater(MALLORY, { status: 'agreement_pending', fundedAmount: 20000 }), 'fully funded');
    for (const status of ['active', 'overdue', 'repaid']) {
      await seedLoan(status, { ...PUBLISHED(), fundedAmount: 20000, lenderIds: [MALLORY] });
      allowed(await syncLater(ALICE, { status, fundedAmount: 20000 }), status);
      assert.equal((await read(offer)).status, status);
      allowed(await syncLater(ALICE, { status, fundedAmount: 20000 }), `${status} again`);
    }
    await seedLoan('rejected');
    await seedOffer('voting');
    allowed(await sync(ALICE, 'rejected'), 'an old copy refreshed');
  });

  it('the app never publishes a copy: status funding, publishedAt, approvedBy, approvedAt', async () => {
    await seedLoan('under_review');
    denied(await sync(ALICE, 'funding'), 'created as funding');
    await seedOffer('under_review');
    denied(await sync(ALICE, 'funding'), 'the borrower');
    denied(await sync(CAROL, 'funding'), 'the guarantor');
    denied(await sync(ALICE, 'under_review', { publishedAt: SERVER_TIME }), 'publishedAt');
    denied(await sync(ALICE, 'under_review', { approvedBy: 'admin:7' }), 'approvedBy');
    denied(await sync(ALICE, 'under_review', { approvedAt: SERVER_TIME }), 'approvedAt');
    denied(await sync(ALICE, 'active'), 'a status the loan does not have');
    denied(await sync(ALICE, 'under_review', { borrowerId: ALICE }), 'naming the borrower');
    allowed(await sync(ALICE, 'under_review'), 'the copy as the loan is');
    // Even once the loan is funding: the panel writes the copy (an old copy is its to refresh).
    await seedLoan('funding', PUBLISHED());
    denied(await sync(ALICE, 'funding'), 'the panel publishes the copy');
    await seedOffer('funding');
    denied(await sync(ALICE, 'funding', { publishedAt: SERVER_TIME }), 'publishedAt moved up the list');
    denied(await sync(ALICE, 'submitted'), 'unpublished with an old status');
    denied(await syncLater(ALICE, { status: 'submitted', fundedAmount: 0 }), 'unpublished by an update');
    allowed(await syncLater(ALICE, { fundedAmount: 0 }), 'the copy as the panel left it');
    // A copy the panel has not refreshed yet is not published by the app.
    await seedOffer('under_review');
    denied(await syncLater(ALICE, { status: 'funding', fundedAmount: 0 }), 'the loan is funding, the copy is not');
  });

  it('once published its terms are the panel\'s: the app only follows the status and the amount funded', async () => {
    const TAMPERED = {
      amount: 10, currency: 'EUR', durationMonths: 60, repaymentFrequency: 'weekly', interestPercent: dbl(90), purpose: 'medical', scoreBand: 'excellent',
      createdAt: new Date(0), votingEndsAt: new Date(), votes: { yes: 9, no: 0 }, publishedAt: SERVER_TIME, approvedBy: 'admin:7', borrowerId: ALICE,
      groupId: G, visibility: 'group', loanId: 'other', regionId: 'reg_india', title: 'x',
    };
    for (const status of ['funding', 'agreement_pending', 'disbursing', 'active', 'overdue', 'defaulted', 'repaid']) {
      const funded = status === 'funding' ? 5000 : 20000;
      await seedLoan(status, { ...PUBLISHED(), fundedAmount: funded, lenderIds: [MALLORY] });
      const step = status === 'funding' ? { fundedAmount: funded } : { status, fundedAmount: funded };
      const fresh = () => seedOffer('funding', { scoreBand: 'poor' });
      await fresh();
      for (const [k, v] of Object.entries(TAMPERED)) {
        denied(await syncLater(ALICE, { ...step, [k]: v }), `${status}: ${k} by the borrower`);
      }
      for (const uid of [CAROL, MALLORY]) {
        for (const k of ['amount', 'interestPercent', 'scoreBand', 'publishedAt']) denied(await syncLater(uid, { ...step, [k]: TAMPERED[k] }), `${status}: ${k} by ${uid}`);
      }
      denied(await sync(ALICE, status, { fundedAmount: funded, scoreBand: 'excellent' }), `${status}: the whole copy, the score band raised`);
      denied(await syncLater(ALICE, { ...step, fundedAmount: funded - 1 }), `${status}: funded less than the loan`);
      denied(await syncLater(ALICE, { ...step, fundedAmount: funded + 1 }), `${status}: funded more than the loan`);
      denied(await syncLater(ALICE, { fundedAmount: null }), `${status}: no amount`);
      denied(await as(ALICE).commit(batchOf([update(offer, { ...step, updatedAt: later(day) })])), `${status}: a date to come`);
      for (const other of ['submitted', 'cancelled', 'active', 'agreement_pending'].filter((x) => x !== status)) {
        denied(await syncLater(ALICE, { ...step, status: other }), `${status}: not the loan's status, ${other}`);
      }
      denied(await syncLater(BOB, step), `${status}: a stranger`);
      if (status !== 'funding') {
        await seedOffer('agreement_pending');
        denied(await syncLater(ALICE, { status: 'funding', fundedAmount: funded }), `${status}: back to funding`);
        await fresh();
      }
      const before = await read(offer);
      allowed(await syncLater(MALLORY, step), `${status}: the app's own update`);
      const after = await read(offer);
      assert.deepEqual({ ...after, updatedAt: 0, status: 0, fundedAmount: 0 }, { ...before, updatedAt: 0, status: 0, fundedAmount: 0 });
      assert.deepEqual([after.status, after.fundedAmount], [status, funded]);
    }
  });

  it('a published request without its copy: the app\'s update finds nothing, and nobody makes the copy again', async () => {
    for (const status of ['funding', 'agreement_pending', 'active']) {
      await seedLoan(status, { ...PUBLISHED(), fundedAmount: 20000, lenderIds: [MALLORY] });
      for (const uid of [ALICE, CAROL, MALLORY]) {
        const r = await syncLater(uid, status === 'funding' ? { fundedAmount: 20000 } : { status, fundedAmount: 20000 });
        assert.ok([403, 404].includes(r.status), `the update of a missing copy: ${r.status}`);
        denied(await sync(uid, status, { fundedAmount: 20000 }), `${status}: the whole copy by ${uid}`);
        denied(await as(uid).commit(batchOf([create(offer, copy(status, { fundedAmount: 20000 }))])), `${status}: created by ${uid}`);
        denied(await as(uid).commit(batchOf([merge(offer, { status, fundedAmount: 20000, updatedAt: SERVER_TIME })])), `${status}: a partial copy by ${uid}`);
      }
      assert.equal(await read(offer), null);
    }
  });

  it('the copy\'s regionId is the loan\'s, wherever it is written, and stays', async () => {
    await seedLoan('guarantor_pending', { regionId: REGION, guarantor: { userId: CAROL, status: 'invited' } });
    denied(await sync(ALICE, 'guarantor_pending', { regionId: OTHER_REGION }), 'created in another region');
    denied(await sync(ALICE, 'guarantor_pending', { regionId: null }), 'created with none');
    allowed(await sync(ALICE, 'guarantor_pending', { regionId: REGION }), 'with the request');
    await seedLoan('submitted', { regionId: REGION });
    denied(await sync(CAROL, 'submitted', { regionId: OTHER_REGION }), 'changed');
    denied(await syncLater(CAROL, { ...copy('submitted'), regionId: DELETE }), 'removed');
    allowed(await sync(CAROL, 'submitted', { regionId: REGION }), 'the same');
    // Published: kept, or added to a copy that has none.
    await seedLoan('funding', { ...PUBLISHED(), regionId: REGION, fundedAmount: 5000, lenderIds: [MALLORY] });
    await seedOffer('funding', { regionId: REGION });
    denied(await syncLater(MALLORY, { fundedAmount: 5000, regionId: OTHER_REGION }), 'published: changed');
    denied(await syncLater(MALLORY, { fundedAmount: 5000, regionId: DELETE }), 'published: removed');
    allowed(await syncLater(MALLORY, { fundedAmount: 5000, regionId: REGION }), 'published: the same');
    await seedOffer('funding');
    denied(await syncLater(MALLORY, { fundedAmount: 5000, regionId: OTHER_REGION }), 'published: another one added');
    allowed(await syncLater(MALLORY, { fundedAmount: 5000, regionId: REGION }), 'published: added');
    await seedLoan('agreement_pending', { ...PUBLISHED(), regionId: REGION, fundedAmount: 20000, lenderIds: [MALLORY] });
    for (const had of [{}, { regionId: REGION }]) {
      await seedOffer('funding', had);
      denied(await syncLater(MALLORY, { status: 'agreement_pending', fundedAmount: 20000, regionId: OTHER_REGION }), 'fully funded: another one');
      allowed(await syncLater(MALLORY, { status: 'agreement_pending', fundedAmount: 20000, regionId: REGION }), 'fully funded: the app\'s update');
      assert.equal((await read(offer)).regionId, REGION);
    }
    // A group's copy too.
    await seedLoan('voting', { ...GROUP, regionId: REGION });
    const group = { visibility: 'group', groupId: G };
    await seedOffer('voting', group);
    denied(await sync(BOB, 'voting', { ...group, regionId: OTHER_REGION }), 'a group\'s: another region');
    allowed(await sync(BOB, 'voting', { ...group, regionId: REGION }), 'a group\'s');
    // An older loan has no region: the app's empty text, or nothing.
    await setUp();
    await seedLoan('submitted', { regionId: '' });
    denied(await sync(ALICE, 'submitted', { regionId: REGION }), 'a region the loan does not name');
    allowed(await sync(ALICE, 'submitted', { regionId: '' }));
  });

  it('a stale published copy (the loan rejected since) is not re-written as published', async () => {
    for (const status of ['rejected', 'cancelled', 'under_review']) {
      await seedLoan(status);
      await seedOffer('funding');
      denied(await syncLater(ALICE, { amount: 10 }), `${status}: its terms, the status kept`);
      denied(await sync(ALICE, 'funding', { amount: 10 }), status);
      allowed(await sync(ALICE, status), `${status}: the app's whole copy`);
    }
  });

  it('a copy\'s visibility is its loan\'s: a group\'s request is not slipped into the Loan Centre', async () => {
    await seedLoan('voting', GROUP);
    const group = { visibility: 'group', groupId: G };
    denied(await sync(ALICE, 'funding'), 'created public and funding');
    allowed(await sync(ALICE, 'voting', group));
    denied(await sync(ALICE, 'funding'), 'made public');
    denied(await as(ALICE).commit(batchOf([update(offer, { visibility: 'public', updatedAt: SERVER_TIME })])), 'made public, the status as it was');
    allowed(await sync(BOB, 'funding', group), 'a group\'s copy: funding as before, by its own vote');
    denied(await sync(BOB, 'funding', { ...group, publishedAt: SERVER_TIME }), 'publishedAt');
    await seedLoan('under_review');
    await seedOffer('under_review');
    denied(await sync(ALICE, 'under_review', { visibility: 'group' }), 'a Loan Centre copy made a group\'s');
  });

  // ---- loan_applications ----

  it('a request is never created published', async () => {
    const id = newKey();
    const request = (extra = {}) => {
      const { noteText, signatureName, signaturePath, ...g } = GUARANTOR;
      const d = {
        id, borrowerId: ALICE, groupId: '', groupName: 'Loan Centre', visibility: 'public', anonymous: true, interestPercent: dbl(0), scoreBand: 'fair', guarantor: { ...g, status: 'invited', invitedAt: SERVER_TIME },
        status: 'guarantor_pending', currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0, durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: 'Stock',
        eligibleVoterIds: [], lenderIds: [], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
      };
      return as(ALICE).commit(batchOf([create(`loan_applications/${id}`, d)]));
    };
    denied(await request({ status: 'funding' }), 'as funding');
    denied(await request({ approvedBy: 'admin:7' }), 'approvedBy');
    denied(await request({ approvedAt: SERVER_TIME }), 'approvedAt');
    denied(await request({ publishedAt: SERVER_TIME }), 'publishedAt');
    allowed(await request());
  });

  it('no client publishes a Loan Centre loan', async () => {
    for (const status of ['submitted', 'under_review', 'voting']) {
      await seedLoan(status, status === 'voting' ? { votingEndsAt: new Date(Date.now() - 1000) } : {});
      for (const uid of [ALICE, CAROL, MALLORY]) {
        denied(await as(uid).commit(batchOf([update(app, { status: 'funding', updatedAt: SERVER_TIME })])), `${uid}, ${status}`);
        denied(await as(uid).commit(batchOf([update(app, { status: 'funding', approvedBy: 'admin:7', approvedAt: SERVER_TIME, publishedAt: SERVER_TIME, updatedAt: SERVER_TIME })])), `${uid} as the panel, ${status}`);
        for (const k of ['approvedBy', 'approvedAt', 'publishedAt']) {
          denied(await as(uid).commit(batchOf([update(app, { [k]: k === 'approvedBy' ? 'admin:7' : SERVER_TIME, updatedAt: SERVER_TIME })])), `${uid}, ${k}`);
        }
      }
    }
    // Slipped into an allowed write.
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    const sign = (extra = {}) => update(app, {
      'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, 'guarantor.respondedAt': SERVER_TIME, 'guarantor.noteText': 'I, Carol C, agree', 'guarantor.signatureName': 'Carol C',
      'guarantor.signaturePath': `loan_guarantors/${L}/${CAROL}/signature.png`, status: 'submitted', updatedAt: SERVER_TIME, ...extra,
    });
    denied(await as(CAROL).commit(batchOf([sign({ status: 'funding' })])), 'the guarantor\'s answer publishes it');
    denied(await as(CAROL).commit(batchOf([sign({ publishedAt: SERVER_TIME })])), 'publishedAt with the answer');
    allowed(await as(CAROL).commit(batchOf([sign()])), 'the answer itself');
    const cancel = (extra = {}) => as(ALICE).commit(batchOf([update(app, { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra })]));
    denied(await cancel({ publishedAt: SERVER_TIME }), 'publishedAt with the cancellation');
    allowed(await cancel(), 'the borrower cancels before it is published');
    await seedLoan('funding', PUBLISHED());
    denied(await cancel(), 'not once published');
    denied(await as(ALICE).commit(batchOf([update(app, { 'guarantor.userId': BOB, updatedAt: SERVER_TIME })])), 'another guarantor');
  });

  // ---- lending ----

  it('anyone lends what is left but the borrower and the guarantor; no group, no voters', async () => {
    await seedLoan('funding', PUBLISHED());
    denied(await as(ALICE).commit(batchOf(await fund(ALICE, 5000))), 'the borrower');
    denied(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))), 'the guarantor');
    denied(await as(EVE).commit(batchOf(await fund(EVE, 5000))), 'restricted for loans');
    denied(await as(MALLORY).commit(batchOf(await fund(MALLORY, 20001))), 'above the amount');
    const f = await fund(MALLORY, 15000);
    denied(await as(MALLORY).commit(batchOf(patch(f, app, (d) => ({ ...d, publishedAt: SERVER_TIME })))), 'publishedAt with a funding');
    denied(await as(MALLORY).commit(batchOf(patch(f, `loan_fundings/${L}_${MALLORY}_1`, (d) => ({ ...d, lenderId: BOB })))), 'in someone else\'s name');
    allowed(await as(MALLORY).commit(batchOf(f)));
    denied(await as(DAVE).commit(batchOf(await fund(DAVE, 5001))), 'above what is left');
    denied(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))), 'the guarantor as the last funder');
    allowed(await as(DAVE).commit(batchOf(await fund(DAVE, 5000))), 'the rest');
    const l = await read(app);
    assert.deepEqual([l.status, l.fundedAmount, l.lenderIds], ['agreement_pending', 20000, [MALLORY, DAVE]]);
    denied(await as(BOB).commit(batchOf(await fund(BOB, 1))), 'already funded');
  });

  it('only once published, and by a gateway too (the heaviest: the whole amount)', async () => {
    for (const status of ['guarantor_pending', 'submitted', 'under_review', 'voting', 'rejected', 'cancelled', 'active']) {
      await seedLoan(status);
      denied(await as(MALLORY).commit(batchOf(await fund(MALLORY, 5000))), status);
    }
    await seedLoan('funding', PUBLISHED());
    denied(await as(CAROL).commit(batchOf(await fund(CAROL, 20000, 1, { funding: gateway() }))), 'the guarantor by a gateway');
    allowed(await as(MALLORY).commit(batchOf(await fund(MALLORY, 20000, 1, { funding: gateway() }))));
  });

  it('a Loan Centre loan without a guarantor (made before they were asked), or with no visibility, is lent to alike', async () => {
    for (const extra of [{ guarantor: undefined }, { guarantor: null }, { visibility: undefined }]) {
      await setUp();
      await seed({ [`financial_accounts/${walletId(MALLORY)}`]: walletDoc(MALLORY, 'XAF', 50000) });
      await seedLoan('funding', { ...PUBLISHED(), ...extra });
      allowed(await as(MALLORY).get(app), 'read to lend');
      denied(await as(ALICE).commit(batchOf(await fund(ALICE, 5000))), 'the borrower');
      allowed(await as(MALLORY).commit(batchOf(await fund(MALLORY, 5000))), JSON.stringify(extra));
    }
  });

  it('a group\'s loan stays with its voters, its guarantor among them', async () => {
    await seedLoan('funding', { ...GROUP, guarantor: GUARANTOR });
    denied(await as(MALLORY).commit(batchOf(await fund(MALLORY, 5000))), 'not a voter');
    denied(await as(ALICE).commit(batchOf(await fund(ALICE, 5000))), 'the borrower');
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))), 'a voter who guarantees it: as before');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 5000))));
  });

  // ---- votes ----

  it('no vote on a Loan Centre loan, whatever its status or voters', async () => {
    for (const extra of [{}, { eligibleVoterIds: [BOB, MALLORY] }, { eligibleVoterIds: [BOB, MALLORY], visibility: undefined }]) {
      await seedLoan('voting', { ...extra, votingEndsAt: later(day) });
      denied(await as(BOB).commit(batchOf(vote(BOB, true))), 'a vote');
      denied(await as(BOB).commit(batchOf([vote(BOB, true)[0]])), 'a vote not counted');
      denied(await as(BOB).commit(batchOf([vote(BOB, true)[1]])), 'a count alone');
      await seedLoan('voting', { ...extra, votingEndsAt: new Date(Date.now() - 1000), votes: { yes: 2, no: 0 } });
      for (const uid of [ALICE, BOB]) {
        denied(await as(uid).commit(batchOf(close('funding'))), `${uid} closes it as approved`);
        denied(await as(uid).commit(batchOf(close('rejected'))), `${uid} closes it as rejected`);
      }
    }
  });

  it('a group\'s vote is unchanged: cast, counted, closed as funding', async () => {
    await seedLoan('voting', GROUP);
    allowed(await as(BOB).commit(batchOf(vote(BOB, true))));
    denied(await as(BOB).commit(batchOf(vote(BOB, true))), 'twice');
    denied(await as(ALICE).commit(batchOf(vote(ALICE, true))), 'the borrower');
    denied(await as(MALLORY).commit(batchOf(vote(MALLORY, true))), 'not a voter');
    allowed(await as(CAROL).commit(batchOf(vote(CAROL, true))));
    denied(await as(MALLORY).commit(batchOf(close('funding'))), 'not a participant');
    allowed(await as(CAROL).commit(batchOf(close('funding'))), 'everyone voted');
    assert.equal((await read(app)).status, 'funding');
  });
});
