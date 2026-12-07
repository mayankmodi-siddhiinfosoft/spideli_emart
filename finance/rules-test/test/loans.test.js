// Member loans (design 3.8): apply (restricted users refused), vote (+1,
// once), close the vote, fund (never beyond the amount), the pay-out by the
// borrower only, repayments, and the lenders' collection bounded by their
// share of the repayments. F18 (APP-SPEC-F18-LOAN-FEES): the fees fixed on
// the request, the pay-out fees posted one by one, and what Spideli
// withholds from a lender's share.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, as, ALICE, BOB, CAROL, EVE, MALLORY, Client, plan, batchOf, create, update, patch, without, read, newKey,
  walletId, platformId, poolFields, gateway, SERVER_TIME, inc, WALLET, seed, union, later, day, dbl, admin, REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const G = 'grp';
const L = 'loan1';

// Spideli's fees on a request (F18) as the app writes them (LoanFees.toMap:
// doubles), for the test region's settings: origination 2 %, premium by band,
// insurer 80 %, commission 10 %, late fee share 50 %. Alice has no credit
// score: Poor.
const PREMIUM = { excellent: 2, good: 3, fair: 4, poor: 5 };
const feesOf = (band = 'poor', extra = {}) => ({
  originationPercent: dbl(2), riskBand: band, insurancePremiumPercent: dbl(PREMIUM[band]), insurerSharePercent: dbl(80),
  lenderCommissionPercent: dbl(10), lateFeePlatformSharePercent: dbl(50), ...extra,
});
const FEES = feesOf();
const INSURER = 'loan_insurance_XAF';

// LoanFees.disbursement(principal): round(x % / 100) as Dart rounds (half
// away from zero), the borrower always gets at least 1.
const pctOf = (amount, percent) => (percent <= 0 || amount <= 0 ? 0 : Math.round((amount * percent) / 100));
function split(principal, f) {
  const origination = Math.min(pctOf(principal, f.originationPercent), Math.max(0, principal - 1));
  const premium = Math.min(pctOf(principal, f.insurancePremiumPercent), Math.max(0, principal - 1 - origination));
  const insurer = Math.min(pctOf(premium, f.insurerSharePercent), premium);
  return { origination, premium, insurer, brokerage: premium - insurer, retained: origination + premium, toBorrower: principal - origination - premium };
}

function seedGroup() {
  return seed({
    [`tontines/${G}`]: { id: G, name: 'Group', currency: 'XAF', contributionAmount: 5000, status: 'active', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL, EVE], membersLimit: 10, currentCycle: 1, createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/${walletId(EVE)}`]: { id: walletId(EVE), kind: 'wallet', userId: EVE, currency: 'XAF', balance: 50000, normalSide: 'credit', status: 'active', lastTxId: '' },
  });
}

// A loan with the fees the app writes (F18); { fees: null }: an older loan,
// made before them.
function seedLoan(status, extra = {}) {
  const data = {
    id: L, borrowerId: ALICE, groupId: G, groupName: 'Group', status, currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0,
    durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: '', eligibleVoterIds: [BOB, CAROL], lenderIds: [],
    votes: { yes: 0, no: 0 }, votingEndsAt: later(day), documents: [], fees: FEES, createdAt: new Date(), ...extra,
  };
  if (data.fees === null) delete data.fees;
  return seed({ [`loan_applications/${L}`]: data });
}

// A request as the app writes it, with its fees ({ fees: null }: without).
function application(uid, id = newKey(), extra = {}) {
  const data = {
    id, borrowerId: uid, groupId: G, groupName: 'Group', status: 'submitted', currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0,
    durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: 'Stock', eligibleVoterIds: [ALICE, BOB, CAROL, EVE].filter((m) => m !== uid),
    lenderIds: [], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
  };
  if (data.fees === null) delete data.fees;
  return create(`loan_applications/${id}`, data);
}

const vote = (uid, approve, { by = 1 } = {}) => [
  create(`loan_votes/${L}_${uid}`, { loanId: L, voterId: uid, approve, comment: '', at: SERVER_TIME }),
  update(`loan_applications/${L}`, { [approve ? 'votes.yes' : 'votes.no']: inc(by), updatedAt: SERVER_TIME }),
];

async function fund(uid, amount, n = 1, { funding = WALLET, from, fundingSource } = {}) {
  const loan = await read(`loan_applications/${L}`);
  const id = `${L}_${uid}_${n}`;
  const last = loan.fundedAmount + amount >= loan.amount;
  const p = plan({
    type: 'loan_funding', from: from ?? (funding.method === 'wallet' ? walletId(uid) : platformId()), to: `loan_${L}`, amount,
    newAccounts: loan.fundedAmount > 0 ? {} : { [`loan_${L}`]: poolFields('loan', L, 'XAF') },
    userIds: [uid], sourceKind: 'loan_fundings', sourceId: id, createdBy: uid, funding,
  });
  return [
    ...p.writes,
    create(`loan_fundings/${id}`, { id, loanId: L, lenderId: uid, borrowerId: loan.borrowerId, amount, currency: 'XAF', status: 'succeeded', funding: funding.method === 'wallet' ? 'wallet' : 'gateway', ...(fundingSource ? { fundingSource } : {}), reference: p.reference, txId: p.txId, requestKey: newKey(), collected: 0, createdAt: SERVER_TIME }),
    update(`loan_applications/${L}`, { fundedAmount: loan.fundedAmount + amount, lenderIds: union(uid), ...(last ? { status: 'agreement_pending', fundedAt: SERVER_TIME } : {}), updatedAt: SERVER_TIME }),
    ...(last ? [create(`loan_agreements/${L}`, {
      loanId: L, borrowerId: loan.borrowerId, version: 1, principal: 20000, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: dbl(12), fee: 400,
      totalRepayable: 20600, latePenaltyPercent: dbl(5), durationMonths: 3, repaymentFrequency: 'monthly', terms: '',
      installments: [{ number: 1, amount: 6867, principal: 6667, interest: 200 }, { number: 2, amount: 6867, principal: 6667, interest: 200 }, { number: 3, amount: 6866, principal: 6666, interest: 200 }],
      createdAt: SERVER_TIME, acceptedAt: null,
    })] : []),
  ];
}

// LoanPlans.accept: an older loan pays the funded amount less the
// agreement's fee (3 lines, the fee to the platform); a loan with fees (F18)
// pays what is left after them and keeps them in its account (2 lines).
async function accept({ to = ALICE } = {}) {
  const loan = await read(`loan_applications/${L}`);
  const ag = await read(`loan_agreements/${L}`);
  const s = loan.fees ? split(loan.fundedAmount, loan.fees) : null;
  const fee = s ? 0 : Math.min(ag.fee, loan.fundedAmount - 1);
  const amount = s ? s.toBorrower : loan.fundedAmount - fee;
  const p = plan({ type: 'loan_disbursement', from: `loan_${L}`, to: walletId(to), amount, fee, userIds: [to], sourceKind: 'loan_disbursements', sourceId: L, createdBy: to, description: 'Loan pay-out' });
  return [
    ...p.writes,
    create(`loan_disbursements/${L}`, {
      id: L, loanId: L, borrowerId: to, amount, fee,
      ...(s ? { originationFee: s.origination, insurancePremium: s.premium, insurerShare: s.insurer, brokerage: s.brokerage, retained: s.retained } : {}),
      currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, paidAt: SERVER_TIME,
    }),
    update(`loan_agreements/${L}`, { acceptedAt: SERVER_TIME }),
    update(`loan_applications/${L}`, { status: 'active', acceptedAt: SERVER_TIME, agreementVersion: 1, disbursedAt: SERVER_TIME, outstandingAmount: ag.totalRepayable, repaidAmount: 0, updatedAt: SERVER_TIME }),
    create(`loan_schedules/${L}`, { loanId: L, borrowerId: to, currency: 'XAF', installments: [{ number: 1, amount: 6867, status: 'upcoming' }, { number: 2, amount: 6867, status: 'upcoming' }, { number: 3, amount: 6866, status: 'upcoming' }], createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}

async function repay(uid, amount, { from = walletId(uid), fundingSource } = {}) {
  const loan = await read(`loan_applications/${L}`);
  const key = newKey();
  const id = `${L}_${key}`;
  const out = loan.outstandingAmount - amount;
  const p = plan({ type: 'loan_repayment', from, to: `loan_${L}`, amount, userIds: [uid], sourceKind: 'loan_repayments', sourceId: id, createdBy: uid });
  return [
    ...p.writes,
    create(`loan_repayments/${id}`, { id, loanId: L, borrowerId: uid, amount, currency: 'XAF', status: 'succeeded', funding: 'wallet', ...(fundingSource ? { fundingSource } : {}), reference: p.reference, txId: p.txId, requestKey: key, createdAt: SERVER_TIME }),
    update(`loan_applications/${L}`, { outstandingAmount: out, repaidAmount: loan.repaidAmount + amount, ...(out === 0 ? { status: 'repaid', repaidAt: SERVER_TIME } : {}), updatedAt: SERVER_TIME }),
  ];
}

async function collect(uid, fundingId, amount) {
  const f = await read(`loan_fundings/${fundingId}`);
  const p = plan({ type: 'loan_lender_payout', from: `loan_${L}`, to: walletId(uid), amount, userIds: [uid], sourceKind: 'loan_fundings', sourceId: fundingId, createdBy: uid });
  return [...p.writes, update(`loan_fundings/${fundingId}`, { collected: f.collected + amount, updatedAt: SERVER_TIME })];
}

// LoanPlans.disbursementFees / disbursementFee (F18): one pay-out fee out of
// the loan account, recorded on loan_disbursements/{id}. [to] / [amount]
// break it; the insurer's account is created by its first credit.
const PAYOUT_FEES = {
  origination: { type: 'loan_origination_fee', amountField: 'originationFee', txField: 'originationTxId', description: 'Loan origination fee' },
  premium: { type: 'loan_insurance_premium', amountField: 'insurerShare', txField: 'insuranceTxId', description: 'Loan insurance premium' },
  brokerage: { type: 'loan_insurance_brokerage', amountField: 'brokerage', txField: 'brokerageTxId', description: 'Loan insurance brokerage' },
};
async function payoutFee(kind, { by = ALICE, to, amount } = {}) {
  const fee = PAYOUT_FEES[kind];
  const d = await read(`loan_disbursements/${L}`);
  const dest = to || (kind === 'premium' ? INSURER : platformId());
  const insurerExists = (await read(`financial_accounts/${INSURER}`)) != null;
  const p = plan({
    type: fee.type, from: `loan_${L}`, to: dest, amount: amount ?? d[fee.amountField],
    newAccounts: dest === INSURER && !insurerExists ? { [INSURER]: { kind: 'insurer_payable' } } : {},
    userIds: [ALICE], sourceKind: 'loan_disbursements', sourceId: L, createdBy: by, description: fee.description,
  });
  return [...p.writes, update(`loan_disbursements/${L}`, { [fee.txField]: p.txId })];
}

// LoanPlans.withhold (F18): Spideli's commission on the interest or its
// share of the late fees, loan_{id} -> platform_{CUR}, in the lender's name;
// the funding's counter grows by the amount. [to] / [field] break it.
async function withhold(uid, fundingId, kind, amount, { to = platformId(), field } = {}) {
  const f = await read(`loan_fundings/${fundingId}`);
  const commission = kind === 'commission';
  const k = field || (commission ? 'commissionWithheld' : 'lateFeeWithheld');
  const p = plan({
    type: commission ? 'loan_interest_commission' : 'loan_late_fee_share', from: `loan_${L}`, to, amount, userIds: [uid],
    sourceKind: 'loan_fundings', sourceId: fundingId, createdBy: uid, description: commission ? 'Spideli commission on interest' : 'Spideli share of late fees',
  });
  return [...p.writes, update(`loan_fundings/${fundingId}`, { [k]: (f[k] || 0) + amount, updatedAt: SERVER_TIME })];
}

describe('member loans', () => {
  beforeEach(async () => {
    await setUp();
    await seedGroup();
  });

  it('a group member applies; a restricted user (loans) is refused; voters must be the whole group', async () => {
    allowed(await as(ALICE).commit(batchOf([application(ALICE)])));
    denied(await as(EVE).commit(batchOf([application(EVE)])), 'financeRestriction scopes [loans]');
    denied(await as(MALLORY).commit(batchOf([application(MALLORY)])), 'not a member of the group');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { eligibleVoterIds: [BOB] })])), 'voters chosen by the borrower');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { amount: 5000000 })])), 'above maxAmount');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { status: 'funding' })])), 'skipping the review');
  });

  // Client point 41: a Professional tontine's loans are capped at a third of
  // the salary its administrator confirmed, in that salary's currency.
  it('a Professional tontine: at most a third of the confirmed salary, none without one', async () => {
    const pro = (extra = {}) => ({ groupId: 'pro', groupName: 'Staff', eligibleVoterIds: [BOB, CAROL], ...extra });
    const salary = (extra = {}) => ({ tontineId: 'pro', userId: ALICE, monthlySalary: 90000, currency: 'XAF', declaredAt: new Date(), confirmedBy: BOB, confirmedAt: new Date(), ...extra });
    await seed({ 'tontines/pro': { id: 'pro', name: 'Staff', type: 'professional', currency: 'XAF', contributionAmount: 5000, status: 'active', adminIds: [BOB], memberIds: [ALICE, BOB, CAROL], membersLimit: 10, currentCycle: 1, createdBy: BOB, createdAt: new Date() } });
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), pro())])), 'no salary declared');
    await seed({ 'member_salaries/pro_alice': salary({ confirmedBy: null, confirmedAt: null }) });
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), pro())])), 'salary not confirmed yet');
    await seed({ 'member_salaries/pro_alice': salary({ currency: 'EUR' }) });
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), pro())])), 'salary in another currency');
    await seed({ 'member_salaries/pro_alice': salary() });
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), pro({ amount: 30000 }))])), 'exactly a third');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), pro({ amount: 30001 }))])), 'above a third');
    await seed({ 'member_salaries/pro_alice': salary({ monthlySalary: 90002 }) });
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), pro({ amount: 30001 }))])), 'floor(90002 / 3) = 30000');
    // Another type of tontine has no cap.
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { amount: 30001 })])), 'a Group tontine');
  });

  it('readable by the borrower, voters and lenders; the credit assessment by the borrower only', async () => {
    await seedLoan('voting');
    await seed({ [`credit_assessments/${L}`]: { loanId: L, borrowerId: ALICE, score: 700 } });
    allowed(await as(ALICE).get(`loan_applications/${L}`));
    allowed(await as(BOB).get(`loan_applications/${L}`));
    allowed(await as(BOB).query('loan_applications', { where: [['eligibleVoterIds', 'array-contains', BOB]] }));
    denied(await as(MALLORY).get(`loan_applications/${L}`));
    allowed(await as(ALICE).get(`credit_assessments/${L}`));
    denied(await as(BOB).get(`credit_assessments/${L}`));
  });

  it('a vote counts +1, once, for an eligible voter only', async () => {
    await seedLoan('voting');
    allowed(await as(BOB).commit(batchOf(vote(BOB, true))));
    denied(await as(BOB).commit(batchOf(vote(BOB, true))), 'voting twice');
    denied(await as(CAROL).commit(batchOf(vote(CAROL, true, { by: 2 }))), '+2');
    denied(await as(CAROL).commit(batchOf([vote(CAROL, false)[0], update(`loan_applications/${L}`, { 'votes.yes': inc(1), updatedAt: SERVER_TIME })])), 'a no counted as a yes');
    denied(await as(CAROL).commit(batchOf([vote(CAROL, true)[1]])), 'a count without its vote');
    denied(await as(MALLORY).commit(batchOf(vote(MALLORY, true))), 'not eligible');
    denied(await as(ALICE).commit(batchOf(vote(ALICE, true))), 'the borrower');
    allowed(await as(CAROL).commit(batchOf(vote(CAROL, false))));
    const l = await read(`loan_applications/${L}`);
    assert.deepEqual(l.votes, { yes: 1, no: 1 });
    allowed(await as(BOB).get(`loan_votes/${L}_${BOB}`));
    denied(await as(CAROL).get(`loan_votes/${L}_${BOB}`), 'another voter\'s vote');
  });

  it('what the app writes when applying: group or Loan Centre, anonymous, rate, score band', async () => {
    const appFields = { visibility: 'group', anonymous: true, interestPercent: dbl(0), scoreBand: 'fair' };
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), appFields)])), 'to the group');
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { ...appFields, visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [] })])), 'to the Loan Centre');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { ...appFields, visibility: 'public', groupId: '', eligibleVoterIds: [BOB] })])), 'the Loan Centre has no voters');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { ...appFields, visibility: 'secret' })])), 'an unknown visibility');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { ...appFields, somethingElse: 1 })])), 'a field the app does not write');
    denied(await as(MALLORY).commit(batchOf([application(MALLORY, newKey(), appFields)])), 'not in the group');
  });

  it('a group admin and its members list it; a stranger does not', async () => {
    await seed({ 'tontines/hr': { id: 'hr', name: 'HR', currency: 'XAF', status: 'active', adminIds: [MALLORY], memberIds: [BOB], createdBy: MALLORY, createdAt: new Date() } });
    allowed(await as(MALLORY).query('tontines', { where: [['adminIds', 'array-contains', MALLORY]] }), 'its HR admin, not a member');
    allowed(await as(BOB).query('tontines', { where: [['memberIds', 'array-contains', BOB]] }), 'a member');
    denied(await as(CAROL).query('tontines', { where: [['adminIds', 'array-contains', MALLORY]] }), 'someone else\'s');
    allowed(await as(MALLORY).get('tontines/hr'));
    denied(await as(CAROL).get('tontines/hr'));
  });

  it('a guarantor finds the request and answers it once', async () => {
    const invited = { guarantor: { userId: CAROL, status: 'invited' }, status: 'guarantor_pending' };
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { guarantor: { userId: ALICE, status: 'invited' }, status: 'guarantor_pending' })])), 'herself');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { guarantor: { userId: CAROL, status: 'invited' } })])), 'not waiting for them');
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), invited)])));
    // F15: the borrower writes only the invitation, never the guarantor's answer.
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { ...invited, guarantor: { ...invited.guarantor, noteText: 'Forged', signatureName: 'Carol C', signaturePath: 'loan_guarantors/x/carol/signature.png' } })])), 'a signed note forged by the borrower');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { ...invited, guarantor: { ...invited.guarantor, status: 'invited', respondedAt: new Date() } })])), 'an answer date set by the borrower');
    // F15: accepting signs the note (LoanPlans.acceptGuarantor).
    const sign = (extra = {}) => update(`loan_applications/${L}`, {
      'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, 'guarantor.respondedAt': SERVER_TIME,
      'guarantor.noteText': 'I, Carol C, agree to be the guarantor of the loan of 20 000 XAF requested by Alice A on Spideli Finance.',
      'guarantor.signatureName': 'Carol C', 'guarantor.signaturePath': `loan_guarantors/${L}/${CAROL}/signature.png`,
      status: 'submitted', updatedAt: SERVER_TIME, ...extra,
    });

    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    allowed(await as(CAROL).query('loan_applications', { where: [['guarantor.userId', '==', CAROL], ['guarantor.status', '==', 'invited'], ['status', '==', 'guarantor_pending']] }));
    denied(await as(MALLORY).query('loan_applications', { where: [['guarantor.userId', '==', CAROL]] }), 'someone else\'s');
    allowed(await as(CAROL).get(`loan_applications/${L}`));
    denied(await as(BOB).commit(batchOf([sign()])), 'not the guarantor');
    denied(await as(CAROL).commit(batchOf([update(`loan_applications/${L}`, { 'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, status: 'submitted', updatedAt: SERVER_TIME })])), 'accepted without signing the note');
    denied(await as(CAROL).commit(batchOf([sign({ 'guarantor.noteText': '' })])), 'an empty note');
    denied(await as(CAROL).commit(batchOf([sign({ 'guarantor.signatureName': '' })])), 'no name typed');
    denied(await as(CAROL).commit(batchOf([sign({ 'guarantor.signaturePath': `loan_guarantors/${L}/${BOB}/signature.png` })])), 'someone else\'s signature');
    denied(await as(CAROL).commit(batchOf([sign({ 'guarantor.invitedAt': SERVER_TIME })])), 'the invitation date changed');
    denied(await as(CAROL).commit(batchOf([sign({ 'guarantor.declineReason': 'x' })])), 'a decline reason on an acceptance');
    allowed(await as(CAROL).commit(batchOf([sign()])));
    const accepted = (await read(`loan_applications/${L}`)).guarantor;
    assert.deepEqual([accepted.status, accepted.signatureName, accepted.signaturePath], ['accepted', 'Carol C', `loan_guarantors/${L}/${CAROL}/signature.png`]);
    denied(await as(CAROL).commit(batchOf([update(`loan_applications/${L}`, { 'guarantor.status': 'declined', status: 'rejected', reason: 'guarantor_declined', updatedAt: SERVER_TIME })])), 'already answered');
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    denied(await as(CAROL).commit(batchOf([update(`loan_applications/${L}`, { 'guarantor.status': 'declined', 'guarantor.noteText': 'signed', status: 'rejected', reason: 'guarantor_declined', updatedAt: SERVER_TIME })])), 'a signed note on a refusal');
    allowed(await as(CAROL).commit(batchOf([update(`loan_applications/${L}`, { 'guarantor.status': 'declined', 'guarantor.respondedAt': SERVER_TIME, 'guarantor.declineReason': 'I cannot take this on now.', status: 'rejected', reason: 'guarantor_declined', updatedAt: SERVER_TIME })])));
    assert.equal((await read(`loan_applications/${L}`)).guarantor.declineReason, 'I cannot take this on now.');
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    denied(await as(BOB).commit(batchOf([update(`loan_applications/${L}`, { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'only the borrower withdraws');
    allowed(await as(ALICE).commit(batchOf([update(`loan_applications/${L}`, { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'a guarantor may never answer: the borrower withdraws');
    denied(await as(CAROL).commit(batchOf([sign()])), 'too late: it was withdrawn');
    // A note already on the loan (written before these rules) is never taken as Carol's signature.
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited', noteText: 'Forged', signatureName: 'Carol C', signaturePath: `loan_guarantors/${L}/${CAROL}/signature.png` } });
    denied(await as(CAROL).commit(batchOf([update(`loan_applications/${L}`, { 'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, 'guarantor.respondedAt': SERVER_TIME, status: 'submitted', updatedAt: SERVER_TIME })])), 'an accept that does not sign the note itself');
  });

  it('a credit score is read by its owner only; extension requests by the loan\'s parties', async () => {
    await seed({ [`credit_scores/${ALICE}`]: { userId: ALICE, score: 712 } });
    allowed(await as(ALICE).get(`credit_scores/${ALICE}`));
    denied(await as(BOB).get(`credit_scores/${ALICE}`));
    await seedLoan('active');
    const ask = (id, by, extra = {}) => create(`loan_extension_requests/${id}`, { id, loanId: L, borrowerId: by, installmentNumber: 1, requestedDays: 7, reason: 'Late salary', status: 'requested', extraInterestPercent: dbl(0), createdAt: SERVER_TIME, ...extra });
    allowed(await as(ALICE).commit(batchOf([ask('e1', ALICE)])));
    denied(await as(BOB).commit(batchOf([ask('e2', BOB)])), 'not the borrower');
    denied(await as(ALICE).commit(batchOf([ask('e3', ALICE, { status: 'approved' })])), 'approving it herself');
    allowed(await as(ALICE).query('loan_extension_requests', { where: [['loanId', '==', L]] }));
    denied(await as(MALLORY).query('loan_extension_requests', { where: [['loanId', '==', L]] }), 'not part of the loan');
  });

  it('a loan with no anonymous copy: a vote tied to the copy is lost whole, and the vote alone goes through', async () => {
    await seedLoan('voting');
    // Builds before 2 Nov 2026 updated the copy in the vote's own write. A loan
    // without a copy then fails as not found (here past the rules, which differ
    // on live), which the app shows as its general error, not as a refusal.
    const tied = await admin.commit(batchOf(vote(BOB, true), [update(`loan_offers/${L}`, { 'votes.yes': inc(1), updatedAt: SERVER_TIME })]));
    assert.equal(tied.status, 404, `expected NOT FOUND, got ${tied.status} ${tied.body}`);
    assert.deepEqual((await read(`loan_applications/${L}`)).votes, { yes: 0, no: 0 }, 'nothing was written');
    allowed(await as(BOB).commit(batchOf(vote(BOB, true))));
    assert.deepEqual((await read(`loan_applications/${L}`)).votes, { yes: 1, no: 0 });
  });

  it('a vote and a funding pass without the anonymous copy; a loan party writes the copy, nobody else, and it names no borrower', async () => {
    const copy = { loanId: L, groupId: G, visibility: 'group', amount: 20000, currency: 'XAF', durationMonths: 3, repaymentFrequency: 'monthly', interestPercent: 0, purpose: 'business', scoreBand: 'fair', status: 'voting', fundedAmount: 0, votes: { yes: 1, no: 0 }, votingEndsAt: null, createdAt: new Date(), updatedAt: SERVER_TIME };
    await seedLoan('voting');
    // No copy exists: the vote is its own write, then the copy follows.
    allowed(await as(BOB).commit(batchOf(vote(BOB, true))));
    allowed(await as(BOB).commit(batchOf([create(`loan_offers/${L}`, copy)])));
    allowed(await as(ALICE).commit(batchOf([update(`loan_offers/${L}`, { status: 'cancelled', updatedAt: SERVER_TIME })])), 'the borrower');
    denied(await as(MALLORY).commit(batchOf([update(`loan_offers/${L}`, { status: 'cancelled', updatedAt: SERVER_TIME })])), 'not part of the loan');
    denied(await as(CAROL).commit(batchOf([update(`loan_offers/${L}`, { borrowerId: ALICE, updatedAt: SERVER_TIME })])), 'naming the borrower');
    allowed(await as(MALLORY).get(`loan_offers/${L}`), 'anonymous: any member may read it');
  });

  it('a vote after votingEndsAt is refused; the close follows the quorum and approval', async () => {
    await seedLoan('voting', { votingEndsAt: new Date(Date.now() - 1000), votes: { yes: 2, no: 0 } });
    denied(await as(BOB).commit(batchOf(vote(BOB, true))), 'after the end');
    const close = (status) => [update(`loan_applications/${L}`, { status, ...(status === 'rejected' ? { reason: 'vote' } : {}), votingClosedAt: SERVER_TIME, updatedAt: SERVER_TIME })];
    denied(await as(BOB).commit(batchOf(close('rejected'))), 'rejecting an approved vote');
    denied(await as(MALLORY).commit(batchOf(close('funding'))), 'not a participant');
    allowed(await as(BOB).commit(batchOf(close('funding'))));
  });

  it('the Loan Centre: any member but the borrower reads a request while it is being funded, and only then; its list is the published copies', async () => {
    const open = [['visibility', '==', 'public'], ['status', '==', 'funding']];
    await seedLoan('funding', { visibility: 'public', groupId: '', eligibleVoterIds: [] });
    allowed(await as(MALLORY).get(`loan_applications/${L}`));
    // A list would give the borrower, the guarantor's note and the documents.
    denied(await as(MALLORY).query('loan_applications', { where: open }), 'a stranger\'s list, though published');
    denied(await as(MALLORY).query('loan_applications', { where: open, limit: 1 }), 'nor one at a time');
    allowed(await as(ALICE).query('loan_applications', { where: [...open, ['borrowerId', '==', ALICE]] }), 'the borrower\'s own');
    await seed({ [`loan_offers/${L}`]: { loanId: L, groupId: '', visibility: 'public', amount: 20000, currency: 'XAF', status: 'funding', fundedAmount: 0, publishedAt: new Date(), updatedAt: new Date() } });
    const listed = await as(MALLORY).query('loan_offers', { where: open });
    allowed(listed, 'the published copy');
    assert.deepEqual(listed.docs.map((d) => d.id), [L]);
    allowed(await new Client('panel', { admin: true }).query('loan_applications', { where: open }), 'the admin');
    denied(await as(MALLORY).query('loan_applications', { where: [['visibility', '==', 'public']] }), 'every status');
    denied(await as(MALLORY).query('loan_applications', { where: [['status', '==', 'funding']] }), 'group requests too');
    for (const status of ['guarantor_pending', 'submitted', 'under_review', 'agreement_pending', 'active', 'rejected', 'cancelled']) {
      await seedLoan(status, { visibility: 'public', groupId: '', eligibleVoterIds: [] });
      denied(await as(MALLORY).get(`loan_applications/${L}`), status);
    }
    await seedLoan('funding');
    denied(await as(MALLORY).get(`loan_applications/${L}`), 'a group request');
  });

  it('the Loan Centre: any member but the borrower lends; the last funder issues the agreement', async () => {
    await seedLoan('funding', { visibility: 'public', groupId: '', eligibleVoterIds: [] });
    await seed({ [`financial_accounts/${walletId(MALLORY)}`]: { id: walletId(MALLORY), kind: 'wallet', userId: MALLORY, currency: 'XAF', balance: 50000, normalSide: 'credit', status: 'active', lastTxId: 'seed' } });
    denied(await as(ALICE).commit(batchOf(await fund(ALICE, 5000))), 'the borrower');
    allowed(await as(MALLORY).commit(batchOf(await fund(MALLORY, 15000))));
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 15000);
    denied(await as(BOB).commit(batchOf(await fund(BOB, 10000))), 'beyond the amount');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 5000))));
    const l = await read(`loan_applications/${L}`);
    assert.equal(l.status, 'agreement_pending');
    assert.deepEqual(l.lenderIds, [MALLORY, BOB]);
    // The borrower carries on as with a group's loan.
    allowed(await as(ALICE).commit(batchOf(await accept())));
    assert.equal((await read(`loan_applications/${L}`)).status, 'active');
  });

  it('a group request stays with its voters: nobody else lends to it', async () => {
    await seedLoan('funding');
    denied(await as(MALLORY).commit(batchOf(await fund(MALLORY, 5000))));
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 5000))));
  });

  it('funding: an eligible member, never beyond the amount, never the borrower; the last funder issues the agreement', async () => {
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 15000);
    denied(await as(CAROL).commit(batchOf(await fund(CAROL, 10000))), 'beyond the amount');
    denied(await as(ALICE).commit(batchOf(await fund(ALICE, 5000))), 'the borrower');
    denied(await as(MALLORY).commit(batchOf(await fund(MALLORY, 5000))), 'not eligible');
    const lastFunding = await fund(CAROL, 5000);
    denied(await as(CAROL).commit(batchOf(patch(lastFunding, `loan_applications/${L}`, (d) => ({ ...d, fundedAmount: 25000 })))), 'fundedAmount not the posting');
    denied(await as(CAROL).commit(batchOf(patch(lastFunding, `loan_agreements/${L}`, (d) => ({ ...d, totalRepayable: 40000 })))), 'agreement above the configured interest');
    denied(await as(CAROL).commit(batchOf(without(lastFunding, `loan_agreements/${L}`))), 'funded without the agreement');
    allowed(await as(CAROL).commit(batchOf(lastFunding)));
    const l = await read(`loan_applications/${L}`);
    assert.equal(l.status, 'agreement_pending');
    assert.deepEqual(l.lenderIds, [BOB, CAROL]);
  });

  it('the pay-out of an older loan (no fees): the borrower only, the whole funded amount (fee to the platform)', async () => {
    await seedLoan('funding', { fees: null });
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    denied(await as(BOB).commit(batchOf(await accept({ to: BOB }))), 'a lender pays the loan out to themself');
    const partial = (await accept()).map((w) => (w.path.startsWith('ledger_transactions/') ? { ...w, data: { ...w.data, lines: [{ ...w.data.lines[0], amount: 10400 }, { ...w.data.lines[1], amount: 10000 }, w.data.lines[2]] } } : w));
    denied(await as(ALICE).commit(batchOf(partial)), 'part of the funded amount');
    denied(await as(ALICE).commit(batchOf(patch(await accept(), `loan_disbursements/${L}`, (d) => ({ ...d, originationFee: 400, retained: 0 })))), 'F18 fields on an older loan');
    allowed(await as(ALICE).commit(batchOf(await accept())));
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 119600);
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 0);
    assert.equal((await read(`loan_applications/${L}`)).outstandingAmount, 20600);
    denied(await as(ALICE).commit(batchOf(await accept())), 'paid out twice');
    denied(await as(ALICE).commit(batchOf(await payoutFee('origination', { amount: 400 }))), 'no pay-out fees on an older loan');
  });

  it('F17: a lender funds and the borrower repays from a pocket, each request naming it', async () => {
    const pkt = (uid) => `pkt_${uid}_abcdefgh1`;
    const pocket = (uid, balance) => ({
      [`wallet_pockets/${pkt(uid)}`]: { id: pkt(uid), userId: uid, regionId: REGION, name: 'Loans', purpose: null, status: 'active', createdAt: new Date(), updatedAt: new Date() },
      [`financial_accounts/pocket_${pkt(uid)}`]: { id: `pocket_${pkt(uid)}`, kind: 'pocket', userId: uid, currency: 'XAF', balance, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    const src = (uid) => ({ type: 'pocket', pocketId: pkt(uid), pocketName: 'Loans', accountId: `pocket_${pkt(uid)}` });
    await seedLoan('funding', { fees: null });
    await seed({ ...pocket(BOB, 20000), ...pocket(ALICE, 20000) });
    denied(await as(BOB).commit(batchOf(await fund(BOB, 15000, 1, { from: `pocket_${pkt(BOB)}` }))), 'funded from a pocket without its fundingSource');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000, 1, { from: `pocket_${pkt(BOB)}`, fundingSource: src(BOB) }))));
    assert.equal((await read(`financial_accounts/pocket_${pkt(BOB)}`)).balance, 5000);
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    allowed(await as(ALICE).commit(batchOf(await accept())));
    denied(await as(ALICE).commit(batchOf(await repay(ALICE, 8000, { from: `pocket_${pkt(BOB)}`, fundingSource: src(BOB) }))), 'repaid from someone else\'s pocket');
    allowed(await as(ALICE).commit(batchOf(await repay(ALICE, 8000, { from: `pocket_${pkt(ALICE)}`, fundingSource: src(ALICE) }))));
    assert.equal((await read(`financial_accounts/pocket_${pkt(ALICE)}`)).balance, 12000);
    assert.equal((await read(`loan_applications/${L}`)).outstandingAmount, 12600);
  });

  it('repayments lower outstandingAmount by exactly the posting; lenders of an older loan (no fees) collect at most their share', async () => {
    await seedLoan('funding', { fees: null });
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    allowed(await as(ALICE).commit(batchOf(await accept())));
    const r = await repay(ALICE, 8000);
    denied(await as(ALICE).commit(batchOf(patch(r, `loan_applications/${L}`, (d) => ({ ...d, outstandingAmount: 0, status: 'repaid', repaidAt: SERVER_TIME })))), 'outstanding cleared by a partial repayment');
    denied(await as(BOB).commit(batchOf(await repay(BOB, 8000))), 'someone else repays as the borrower');
    allowed(await as(ALICE).commit(batchOf(r)));
    assert.equal((await read(`loan_applications/${L}`)).outstandingAmount, 12600);
    // repaid 8000: Bob (15000 of 20000) may collect floor(8000 x 15000 / 20000) = 6000, Carol 2000.
    denied(await as(BOB).commit(batchOf(await collect(BOB, `${L}_${BOB}_1`, 6001))), 'above the share');
    denied(await as(CAROL).commit(batchOf(await collect(CAROL, `${L}_${BOB}_1`, 1000))), 'on someone else\'s funding');
    denied(await as(BOB).commit(batchOf(await withhold(BOB, `${L}_${BOB}_1`, 'commission', 100))), 'no commission on an older loan');
    allowed(await as(BOB).commit(batchOf(await collect(BOB, `${L}_${BOB}_1`, 4000))));
    denied(await as(BOB).commit(batchOf(await collect(BOB, `${L}_${BOB}_1`, 2001))), 'the rest of the share + 1');
    allowed(await as(BOB).commit(batchOf(await collect(BOB, `${L}_${BOB}_1`, 2000))));
    allowed(await as(CAROL).commit(batchOf(await collect(CAROL, `${L}_${CAROL}_1`, 2000))));
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 0);
  });

  it('the borrower adds supporting documents one at a time, while waiting for the guarantor too, until it is approved', async () => {
    const path = `loan_applications/${L}`;
    const doc = (n) => ({ name: `Bill ${n}`, storagePath: `loan_documents/${ALICE}/${L}/bill_${n}.pdf` });
    const add = (n, extra = {}) => batchOf([update(path, { documents: union(doc(n)), updatedAt: SERVER_TIME, ...extra })]);
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    denied(await as(CAROL).commit(add(1)), 'the guarantor');
    denied(await as(MALLORY).commit(add(1)), 'a stranger');
    denied(await as(ALICE).commit(add(1, { status: 'submitted' })), 'answering for the guarantor with it');
    denied(await as(ALICE).commit(add(1, { 'guarantor.status': 'accepted' })), 'accepting for the guarantor with it');
    allowed(await as(ALICE).commit(add(1)), 'waiting for the guarantor');
    allowed(await as(ALICE).commit(add(2)), 'a second one');
    denied(await as(ALICE).commit(batchOf([update(path, { documents: union(doc(3), doc(4)), updatedAt: SERVER_TIME })])), 'two at once');
    denied(await as(ALICE).commit(batchOf([update(path, { documents: [], updatedAt: SERVER_TIME })])), 'taken away');
    const l = await read(path);
    assert.deepEqual([l.status, l.guarantor.status, l.documents.length], ['guarantor_pending', 'invited', 2]);
    for (const status of ['submitted', 'under_review', 'voting']) {
      await seedLoan(status);
      allowed(await as(ALICE).commit(add(1)), status);
    }
    for (const status of ['funding', 'agreement_pending', 'active', 'repaid', 'rejected', 'cancelled']) {
      await seedLoan(status);
      denied(await as(ALICE).commit(add(1)), status);
    }
  });

  it('the borrower cancels before money is committed, not after', async () => {
    await seedLoan('voting');
    const cancel = [update(`loan_applications/${L}`, { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })];
    denied(await as(BOB).commit(batchOf(cancel)));
    allowed(await as(ALICE).commit(batchOf(cancel)));
    await seedLoan('active');
    denied(await as(ALICE).commit(batchOf(cancel)));
  });

  // ---- F18: Spideli's fees on a loan (APP-SPEC-F18-LOAN-FEES) ----

  it('F18: a request carries the region\'s fees for the borrower\'s risk band, and nothing else', async () => {
    allowed(await as(ALICE).commit(batchOf([application(ALICE)])), 'no credit score: Poor, premium 5 %');
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: { ...FEES, originationPercent: 2, insurerSharePercent: 80 } })])), 'the same percentages as integers');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: null })])), 'without fees');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor', { originationPercent: dbl(1) }) })])), 'a lower origination fee');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor', { insurancePremiumPercent: dbl(4) }) })])), 'another band\'s premium');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('excellent') })])), 'a better band than her score');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor', { insurerSharePercent: dbl(50) }) })])), 'another insurer share');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor', { lenderCommissionPercent: dbl(0) }) })])), 'no commission');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor', { lateFeePlatformSharePercent: dbl(0) }) })])), 'no late fee share');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor', { discount: dbl(1) }) })])), 'a field the app does not write');
    const { lateFeePlatformSharePercent, ...missing } = FEES;
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: missing })])), 'a percentage missing');
    // A score of 760: Excellent; a stored band wins over the score.
    await seed({ [`credit_scores/${ALICE}`]: { userId: ALICE, score: 760 } });
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('excellent') })])), 'score 760');
    denied(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('poor') })])), 'Poor with a score of 760');
    await seed({ [`credit_scores/${ALICE}`]: { userId: ALICE, score: 500, band: ' Good ' } });
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('good') })])), 'its band');
    await seed({ [`credit_scores/${ALICE}`]: { userId: ALICE, score: 600 } });
    allowed(await as(ALICE).commit(batchOf([application(ALICE, newKey(), { fees: feesOf('fair') })])), 'score 600: Fair');
  });

  it('F18: the agreement of a loan with fees carries its origination fee', async () => {
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    const last = await fund(CAROL, 5000);
    denied(await as(CAROL).commit(batchOf(patch(last, `loan_agreements/${L}`, (d) => ({ ...d, fee: 300 })))), 'a lower fee than the origination fee');
    allowed(await as(CAROL).commit(batchOf(last)));
    assert.equal((await read(`loan_agreements/${L}`)).fee, 400);
  });

  it('F18: no member takes the insurer account loan_insurance_{CUR}: not as a loan pool, and a premium never goes to an account of another kind', async () => {
    // A request whose id makes its pool account loan_insurance_XAF.
    await seed({
      'loan_applications/insurance_XAF': { id: 'insurance_XAF', borrowerId: MALLORY, groupId: '', groupName: 'Loan Centre', visibility: 'public', status: 'funding', currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0,
        durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: '', eligibleVoterIds: [], lenderIds: [], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: new Date() },
    });
    denied(await as(MALLORY).commit(batchOf([create(`financial_accounts/${INSURER}`, { ...poolFields('loan', 'insurance_XAF', 'XAF'), id: INSURER, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'the insurer id as a loan pool');
    // Even if such an account existed (written before this rule), a premium never goes to it.
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    allowed(await as(ALICE).commit(batchOf(await accept())));
    await seed({ [`financial_accounts/${INSURER}`]: { id: INSURER, kind: 'loan', refId: 'insurance_XAF', currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' } });
    denied(await as(ALICE).commit(batchOf(await payoutFee('premium'))), 'the premium to a loan account named like the insurer\'s');
  });

  it('F18: the pay-out of a loan with fees: the borrower receives the principal less the fees; each fee is its own posting, once', async () => {
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    // 20000, Poor: origination 400, premium 1000 (insurer 800, brokerage 200), the borrower 18600.
    const acc = await accept();
    assert.deepEqual(split(20000, { originationPercent: 2, insurancePremiumPercent: 5, insurerSharePercent: 80 }), { origination: 400, premium: 1000, insurer: 800, brokerage: 200, retained: 1400, toBorrower: 18600 });
    denied(await as(ALICE).commit(batchOf(patch(acc, `loan_disbursements/${L}`, (d) => ({ ...d, insurerShare: 1000, brokerage: 0 })))), 'another split of the premium');
    denied(await as(ALICE).commit(batchOf(patch(acc, `loan_disbursements/${L}`, (d) => ({ ...d, originationFee: 0, retained: 1000 })))), 'skipping the origination fee');
    const old = plan({ type: 'loan_disbursement', from: `loan_${L}`, to: walletId(ALICE), amount: 19600, fee: 400, userIds: [ALICE], sourceKind: 'loan_disbursements', sourceId: L, createdBy: ALICE });
    const oldShape = [...old.writes, ...acc.filter((w) => !w.path.startsWith('ledger_transactions/') && !w.path.startsWith('financial_accounts/')).map((w) => (w.path === `loan_disbursements/${L}`
      ? { ...w, data: { id: L, loanId: L, borrowerId: ALICE, amount: 19600, fee: 400, currency: 'XAF', status: 'succeeded', reference: old.reference, txId: old.txId, paidAt: SERVER_TIME } } : w))];
    denied(await as(ALICE).commit(batchOf(oldShape)), 'paid out as an older loan (only the origination fee kept)');
    allowed(await as(ALICE).commit(batchOf(acc)));
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 118600);
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 1400);

    // The origination fee: never another amount, never by a lender, never two fees in one batch, once.
    denied(await as(ALICE).commit(batchOf(await payoutFee('origination', { amount: 401 }))), 'origination 401');
    denied(await as(ALICE).commit(batchOf(await payoutFee('origination', { amount: 399 }))), 'origination 399');
    denied(await as(BOB).commit(batchOf(await payoutFee('origination', { by: BOB }))), 'by a lender');
    denied(await as(ALICE).commit(batchOf(await payoutFee('origination', { to: walletId(ALICE) }))), 'to the borrower\'s wallet');
    denied(await as(ALICE).commit(batchOf([...(await payoutFee('origination')), ...(await payoutFee('brokerage'))])), 'two fees in one batch');
    allowed(await as(ALICE).commit(batchOf(await payoutFee('origination'))));
    denied(await as(ALICE).commit(batchOf(await payoutFee('origination'))), 'the origination fee twice');

    // The insurer's share: to loan_insurance_XAF (created by this first credit), never to the platform.
    denied(await as(ALICE).commit(batchOf(await payoutFee('premium', { to: platformId() }))), 'the premium to the platform');
    denied(await as(ALICE).commit(batchOf(await payoutFee('premium', { amount: 1000 }))), 'the whole premium to the insurer');
    denied(await as(ALICE).commit(batchOf([create(`financial_accounts/${INSURER}`, { id: INSURER, kind: 'insurer_payable', currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'the insurer account opened empty');
    allowed(await as(ALICE).commit(batchOf(await payoutFee('premium'))));
    const insurer = await read(`financial_accounts/${INSURER}`);
    assert.equal(insurer.kind, 'insurer_payable');
    assert.equal(insurer.balance, 800);
    denied(await as(ALICE).get(`financial_accounts/${INSURER}`), 'no client reads the insurer account');
    denied(await as(ALICE).commit(batchOf(await payoutFee('premium'))), 'the premium twice');

    // Spideli's brokerage, then nothing is left.
    denied(await as(ALICE).commit(batchOf(await payoutFee('brokerage', { to: INSURER }))), 'the brokerage to the insurer');
    allowed(await as(ALICE).commit(batchOf(await payoutFee('brokerage'))));
    denied(await as(ALICE).commit(batchOf(await payoutFee('brokerage'))), 'the brokerage twice');
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 0);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 600);
    const d = await read(`loan_disbursements/${L}`);
    assert.ok(d.originationTxId && d.insuranceTxId && d.brokerageTxId);
    allowed(await as(ALICE).get(`ledger_transactions/${d.originationTxId}`), 'the fee shows in the borrower\'s history');
  });

  it('F18: the pay-out fees round as the app does (half away from zero)', async () => {
    // 10025 at 2 %: 200.5 -> 201; premium 5 %: 501.25 -> 501; insurer 80 %: 400.8 -> 401.
    await seedLoan('agreement_pending', { amount: 10025, fundedAmount: 10025, lenderIds: [BOB] });
    await seed({
      [`financial_accounts/loan_${L}`]: { id: `loan_${L}`, kind: 'loan', refId: L, currency: 'XAF', balance: 10025, normalSide: 'credit', status: 'active', lastTxId: 'seed' },
      [`loan_agreements/${L}`]: { loanId: L, borrowerId: ALICE, version: 1, principal: 10025, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: 12, fee: 201, totalRepayable: 10326, latePenaltyPercent: 5, durationMonths: 3, repaymentFrequency: 'monthly', terms: '', installments: [], createdAt: new Date(), acceptedAt: null },
    });
    const acc = await accept();
    const rec = acc.find((w) => w.path === `loan_disbursements/${L}`).data;
    assert.deepEqual([rec.originationFee, rec.insurancePremium, rec.insurerShare, rec.brokerage, rec.retained, rec.amount], [201, 501, 401, 100, 702, 9323]);
    denied(await as(ALICE).commit(batchOf(patch(acc, `loan_disbursements/${L}`, (d) => ({ ...d, originationFee: 200, retained: 701 })))), 'rounded half down');
    allowed(await as(ALICE).commit(batchOf(acc)));
  });

  it('F18: a lender\'s share less Spideli\'s commission and late fee share; the total never above the share', async () => {
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    allowed(await as(ALICE).commit(batchOf(await accept())));
    allowed(await as(ALICE).commit(batchOf(await repay(ALICE, 8000))));
    // Repaid 8000 of a schedule whose first installment carries a late fee
    // of 100 (interest 200 each): covered late fees 100, interest 400. Bob
    // (15000 of 20000): gross 6000, interest 300 -> commission 30, late fees
    // 75 -> Spideli's share 37, net 5933 (LenderShare.parts).
    const BF = `${L}_${BOB}_1`;
    denied(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'commission', 30, { to: walletId(BOB) }))), 'the commission to the lender\'s wallet');
    denied(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'commission', 30, { field: 'lateFeeWithheld' }))), 'the commission counted as late fees');
    denied(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'commission', 6001))), 'above the share');
    denied(await as(CAROL).commit(batchOf(await withhold(CAROL, BF, 'commission', 30))), 'on someone else\'s funding');
    denied(await as(ALICE).commit(batchOf(await withhold(ALICE, BF, 'commission', 30))), 'by the borrower');
    allowed(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'commission', 30))));
    allowed(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'late', 37))));
    denied(await as(BOB).commit(batchOf(await collect(BOB, BF, 5934))), 'the net share + 1');
    allowed(await as(BOB).commit(batchOf(await collect(BOB, BF, 5933))));
    const f = await read(`loan_fundings/${BF}`);
    assert.deepEqual([f.collected, f.commissionWithheld, f.lateFeeWithheld], [5933, 30, 37]);
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000 - 15000 + 5933);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 67);
    // Settled (5933 + 30 + 37 = 6000): nothing more until the next repayment.
    denied(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'commission', 1))), 'a withholding beyond the share');
    denied(await as(BOB).commit(batchOf(await withhold(BOB, BF, 'late', 1))), 'a late fee share beyond the share');
    denied(await as(BOB).commit(batchOf(await collect(BOB, BF, 1))), 'a payout beyond the share');
    denied(await as(BOB).commit(batchOf([update(`loan_fundings/${BF}`, { commissionWithheld: 31, updatedAt: SERVER_TIME })])), 'a counter without its posting');
    denied(await as(BOB).commit(batchOf([update(`loan_fundings/${BF}`, { collected: 5000, updatedAt: SERVER_TIME })])), 'a counter going down');
    // Carol (5000): gross 2000, commission 10, late 12, net 1978.
    allowed(await as(CAROL).commit(batchOf(await withhold(CAROL, `${L}_${CAROL}_1`, 'commission', 10))));
    allowed(await as(CAROL).commit(batchOf(await withhold(CAROL, `${L}_${CAROL}_1`, 'late', 12))));
    allowed(await as(CAROL).commit(batchOf(await collect(CAROL, `${L}_${CAROL}_1`, 1978))));
    // What stays in the loan account: the pay-out fees not posted yet (1400).
    assert.equal((await read(`financial_accounts/loan_${L}`)).balance, 1400);
  });

  it('F18: no withholding on a loan whose fees have no commission or late fee share', async () => {
    await seedLoan('funding', { fees: feesOf('poor', { lenderCommissionPercent: dbl(0), lateFeePlatformSharePercent: dbl(0) }) });
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))));
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))));
    allowed(await as(ALICE).commit(batchOf(await accept())));
    allowed(await as(ALICE).commit(batchOf(await repay(ALICE, 8000))));
    denied(await as(BOB).commit(batchOf(await withhold(BOB, `${L}_${BOB}_1`, 'commission', 30))), 'commission 0 %');
    denied(await as(BOB).commit(batchOf(await withhold(BOB, `${L}_${BOB}_1`, 'late', 30))), 'late fee share 0 %');
    allowed(await as(BOB).commit(batchOf(await collect(BOB, `${L}_${BOB}_1`, 6000))), 'the whole share');
  });
});
